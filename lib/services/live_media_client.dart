// WebRTC to our own media server, over WHIP (publish) and WHEP (watch).
//
// Both are the same three steps and need no SDK: build a peer connection,
// POST the local SDP offer to the URL the backend issued, set the answer
// that comes back. The signed token is already inside that URL, so there is
// nothing else to authenticate with and no signalling socket to keep alive —
// once the answer is set, media flows phone↔server directly and the
// connection objects below exist only to be disposed of later.
//
// Why the offer waits for ICE: the server does not accept trickled
// candidates, so they have to travel inside the offer. _gatherIce waits for
// gathering to finish but gives up quickly — a viewer whose TURN relay is
// slow to answer should start watching with the candidates we already have
// instead of watching a spinner.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;

import '../models/live_session.dart';

/// How long to let ICE gathering run before posting the offer anyway.
/// Host candidates appear in milliseconds; this budget is really for the
/// TURN relay candidate, which only viewers behind carrier NAT need.
const _iceGatherBudget = Duration(seconds: 3);

/// A live-media failure already phrased for the user. The screens show
/// [message] as-is, so everything thrown from here is in Arabic.
class LiveMediaException implements Exception {
  final String message;
  const LiveMediaException(this.message);

  @override
  String toString() => message;
}

/// Where a connection is in its life: the screens use this to choose
/// between a spinner, the picture, and an error.
enum LiveMediaState { connecting, live, reconnecting, failed }

typedef LiveMediaStateCallback = void Function(LiveMediaState state);

LiveMediaState _stateOf(RTCPeerConnectionState raw) {
  switch (raw) {
    case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
      return LiveMediaState.live;
    case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
      return LiveMediaState.reconnecting;
    case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
    case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
      return LiveMediaState.failed;
    default:
      return LiveMediaState.connecting;
  }
}

Future<RTCPeerConnection> _newConnection(LiveStreamCredentials credentials) {
  return createPeerConnection({
    'iceServers': credentials.iceServers,
    // Unified plan is the only semantics WHIP/WHEP are specified against.
    'sdpSemantics': 'unified-plan',
  });
}

Future<void> _gatherIce(RTCPeerConnection pc) async {
  if (pc.iceGatheringState ==
      RTCIceGatheringState.RTCIceGatheringStateComplete) {
    return;
  }
  final gathered = Completer<void>();
  pc.onIceGatheringState = (state) {
    if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
        !gathered.isCompleted) {
      gathered.complete();
    }
  };
  await gathered.future.timeout(_iceGatherBudget, onTimeout: () {});
  pc.onIceGatheringState = null;
}

/// POSTs [pc]'s offer to [url] and applies the answer. One round trip is
/// the whole of WHIP/WHEP signalling.
Future<void> _exchangeSdp(RTCPeerConnection pc, String url) async {
  final offer = await pc.createOffer();
  await pc.setLocalDescription(offer);
  await _gatherIce(pc);
  final local = await pc.getLocalDescription();

  final http.Response response;
  try {
    response = await http.post(
      Uri.parse(url),
      headers: const {'Content-Type': 'application/sdp'},
      body: local?.sdp ?? offer.sdp,
    );
  } catch (_) {
    // Never reached the box at all: no DNS, no route, or the phone lost
    // its connection between fetching the credentials and using them.
    throw const LiveMediaException('تعذّر الوصول إلى خادم البث — تحقّق من اتصالك');
  }

  if (response.statusCode != 200 && response.statusCode != 201) {
    throw LiveMediaException(_messageForStatus(response.statusCode));
  }

  await pc.setRemoteDescription(
    RTCSessionDescription(_answerSdpFrom(response.body), 'answer'),
  );
}

/// WHIP/WHEP answer with the raw SDP as the body; the server's older
/// non-standard endpoints wrap it in `{"code":0,"sdp":"..."}`. Accepting
/// both costs four lines and means a server-side endpoint change cannot
/// break published apps.
String _answerSdpFrom(String body) {
  final trimmed = body.trimLeft();
  if (!trimmed.startsWith('{')) return body;
  try {
    final decoded = jsonDecode(trimmed) as Map<String, dynamic>;
    final sdp = decoded['sdp'] as String?;
    if (sdp != null && sdp.isNotEmpty) return sdp;
  } catch (_) {
    // Fall through: whatever it is, it is not an answer we can use.
  }
  throw const LiveMediaException('ردّ خادم البث غير مفهوم');
}

String _messageForStatus(int status) {
  // The token travels in the URL and expires, so 401/403/404 here is
  // almost always "your credentials went stale while you were away"
  // rather than anything the viewer did wrong.
  if (status == 401 || status == 403) {
    return 'انتهت صلاحية الإذن بالبث — أعد المحاولة';
  }
  if (status == 404) return 'البث غير موجود على الخادم';
  return 'تعذّر بدء البث (خطأ $status)';
}

/// The store owner's side: camera and microphone out to the server.
class LiveBroadcastConnection {
  final RTCPeerConnection _pc;

  /// The camera feed, for the local preview. Owned by this object.
  final MediaStream localStream;

  bool _disposed = false;

  /// Set once [reconnect] has closed [_pc], which can happen while this
  /// object still owns the camera (the new publish failed).
  bool _pcClosed = false;

  LiveBroadcastConnection._(this._pc, this.localStream);

  static Future<LiveBroadcastConnection> publish(
    LiveStreamCredentials credentials, {
    LiveMediaStateCallback? onState,
  }) async {
    final url = credentials.whipUrl;
    if (url == null || url.isEmpty) {
      throw const LiveMediaException('لم يصل عنوان النشر من الخادم');
    }

    final stream = await _openCamera();
    try {
      final pc = await _publishOn(credentials, stream, onState);
      return LiveBroadcastConnection._(pc, stream);
    } catch (_) {
      // Release the camera before rethrowing: a failed attempt that keeps
      // the lens open means the retry cannot get it.
      for (final track in stream.getTracks()) {
        await track.stop();
      }
      await stream.dispose();
      rethrow;
    }
  }

  /// A new peer connection carrying [stream] to the WHIP URL in
  /// [credentials]. Closes its own connection on failure; the stream is the
  /// caller's.
  static Future<RTCPeerConnection> _publishOn(
    LiveStreamCredentials credentials,
    MediaStream stream,
    LiveMediaStateCallback? onState,
  ) async {
    final url = credentials.whipUrl;
    if (url == null || url.isEmpty) {
      throw const LiveMediaException('لم يصل عنوان النشر من الخادم');
    }
    final pc = await _newConnection(credentials);
    pc.onConnectionState = (state) => onState?.call(_stateOf(state));
    RTCRtpSender? videoSender;
    for (final track in stream.getTracks()) {
      final sender = await pc.addTrack(track, stream);
      if (track.kind == 'video') videoSender = sender;
    }
    try {
      await _exchangeSdp(pc, url);
    } catch (_) {
      await pc.close();
      rethrow;
    }
    if (videoSender != null) await _tuneVideoSender(videoSender);
    return pc;
  }

  /// Ceiling for the seller's upload. Enough for a clear 720p picture of
  /// cloth and labels; above it an Iraqi 4G uplink starts dropping packets.
  static const _maxVideoBitrate = 2500000;

  /// What to give up when the connection weakens. WebRTC's default lowers
  /// the resolution first, which is right for a face on a call and wrong
  /// here: a seller shows fabric, stitching and price tags, and the buyer
  /// needs them sharp more than they need the movement smooth. So the
  /// picture keeps its size and the frame rate drops instead.
  ///
  /// After the answer, not before: the encodings only exist once the
  /// connection has been negotiated. A phone that refuses the settings
  /// still streams with the defaults, which is not worth failing over.
  static Future<void> _tuneVideoSender(RTCRtpSender sender) async {
    try {
      final params = sender.parameters;
      final encodings = params.encodings;
      if (encodings == null || encodings.isEmpty) {
        params.encodings = [RTCRtpEncoding(maxBitrate: _maxVideoBitrate, maxFramerate: 30)];
      } else {
        for (final e in encodings) {
          e.maxBitrate = _maxVideoBitrate;
          e.maxFramerate = 30;
          e.scaleResolutionDownBy = 1.0;
        }
      }
      params.degradationPreference = RTCDegradationPreference.MAINTAIN_RESOLUTION;
      await sender.setParameters(params);
    } catch (_) {}
  }

  /// Publishes the same camera again on a new connection, with
  /// [credentials] fetched fresh for this attempt: the ones from the first
  /// publish may have expired, and SRS checks the token on every publish.
  ///
  /// The old connection is closed first, not after: SRS allows one
  /// publisher per stream, so while it still holds the old one the new
  /// offer is refused as busy. Its state callback is cut before closing, or
  /// the close itself would report `failed` and start another reconnect.
  ///
  /// The camera stays open throughout, so the seller's preview never goes
  /// black. On success the returned object owns the camera and this one is
  /// spent; on failure this one still owns it and can be retried.
  Future<LiveBroadcastConnection> reconnect(
    LiveStreamCredentials credentials, {
    LiveMediaStateCallback? onState,
  }) async {
    if (_disposed) {
      throw const LiveMediaException('انتهى هذا الاتصال');
    }
    if (!_pcClosed) {
      _pcClosed = true;
      _pc.onConnectionState = null;
      await _pc.close();
    }
    final pc = await _publishOn(credentials, localStream, onState);
    _disposed = true; // the camera now belongs to the new connection
    return LiveBroadcastConnection._(pc, localStream);
  }

  /// The seller films merchandise, so the back camera is the useful
  /// default. 720p is what every phone we support can capture and roughly
  /// what an Iraqi mobile uplink can carry.
  ///
  /// Asked for in landscape (1280×720) although the phone is held upright:
  /// camera sensors list their sizes that way and the picture is rotated
  /// afterwards. The old request, 720×1280, matched no size the sensor
  /// offers, so on many phones it failed and the fallback below opened
  /// the camera at the driver's default — often 640×480.
  ///
  /// Then 540p, then whatever the camera gives: a weak camera goes live in
  /// lower quality rather than not at all.
  static Future<MediaStream> _openCamera() async {
    Map<String, dynamic> sized(String w, String h) => {
          'audio': true,
          'video': {
            'mandatory': {
              'minWidth': w,
              'minHeight': h,
              'minFrameRate': '24',
            },
            'facingMode': 'environment',
            'optional': <dynamic>[],
          },
        };
    for (final constraints in [
      sized('1280', '720'),
      sized('960', '540'),
      <String, dynamic>{
        'audio': true,
        'video': {'facingMode': 'environment'},
      },
    ]) {
      try {
        return await navigator.mediaDevices.getUserMedia(constraints);
      } catch (_) {
        continue;
      }
    }
    throw const LiveMediaException('تعذّر فتح الكاميرا أو الميكروفون');
  }

  MediaStreamTrack? get _videoTrack {
    final tracks = localStream.getVideoTracks();
    return tracks.isEmpty ? null : tracks.first;
  }

  /// Flips between the lenses without touching the connection: the track
  /// stays the same object, so the server never sees an interruption.
  Future<void> switchCamera() async {
    final track = _videoTrack;
    if (track == null) {
      throw const LiveMediaException('لا توجد كاميرا لتبديلها');
    }
    await Helper.switchCamera(track);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final track in localStream.getTracks()) {
      await track.stop();
    }
    await localStream.dispose();
    if (!_pcClosed) {
      _pcClosed = true;
      _pc.onConnectionState = null;
      await _pc.close();
    }
  }
}

/// A viewer's side: the broadcaster's audio and video in, nothing out.
class LiveWatchConnection {
  final RTCPeerConnection _pc;
  bool _disposed = false;

  LiveWatchConnection._(this._pc);

  /// [onStream] fires once the server's track arrives — which is a
  /// separate moment from the connection going [LiveMediaState.live], and
  /// the one the picture actually depends on.
  static Future<LiveWatchConnection> watch(
    LiveStreamCredentials credentials, {
    required void Function(MediaStream stream) onStream,
    LiveMediaStateCallback? onState,
  }) async {
    final url = credentials.whepUrl;
    if (url == null || url.isEmpty) {
      throw const LiveMediaException('لم يصل عنوان المشاهدة من الخادم');
    }

    final pc = await _newConnection(credentials);
    pc.onConnectionState = (state) => onState?.call(_stateOf(state));
    pc.onTrack = (event) {
      if (event.streams.isNotEmpty) onStream(event.streams.first);
    };

    // Receive-only on both kinds: without these the offer would carry no
    // media lines at all and the server would have nothing to answer.
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );

    try {
      await _exchangeSdp(pc, url);
    } catch (_) {
      await pc.close();
      rethrow;
    }

    return LiveWatchConnection._(pc);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    // Cut the callbacks first: closing reports `failed`, and a screen that
    // reconnects on `failed` would otherwise answer its own hang-up.
    _pc.onConnectionState = null;
    _pc.onTrack = null;
    await _pc.close();
  }
}
