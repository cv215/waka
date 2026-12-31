import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'voice_line_base.dart';

VoiceLine openVoiceLine() => BrowserVoiceLine();

/// The browser's own voice call: nothing to load.
class BrowserVoiceLine extends VoiceLine {
  web.MediaStream? _microphone;
  web.RTCPeerConnection? _peer;
  web.HTMLAudioElement? _heard;
  web.AudioContext? _tone;
  Timer? _again;
  web.WakeLockSentinel? _lit;
  bool _closed = false;

  @override
  bool get hasSpeaker => false;
  @override
  void speaker(bool on) {}

  @override
  Future<void> open() async {
    try {
      // Made during the touch: Safari then lets it sound.
      _heard = web.HTMLAudioElement()..autoplay = true;
      try { _tone = web.AudioContext()..resume(); } on Object { /* no waiting tone: the card says that it rings */ }
      final microphone = await web.window.navigator.mediaDevices.getUserMedia(web.MediaStreamConstraints(
          audio: {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true, 'channelCount': 1}.jsify()!)).toDart;
      _microphone = microphone;
      if (_closed) return _silence();
    } on Object catch (error) {
      throw VoiceLineProblem.ofMicrophone(error);
    }
    try {
      final lit = await web.window.navigator.wakeLock.request('screen').toDart;
      if (_closed) { await lit.release().toDart; } else { _lit = lit; }
    } on Object { /* the screen goes off as usual */ }
  }

  web.RTCPeerConnection _open(VoiceRelay relay) {
    final microphone = _microphone;
    if (_closed || microphone == null) throw const VoiceLineProblem(VoiceLineTrouble.network);
    final peer = _peer = web.RTCPeerConnection(web.RTCConfiguration(
      iceServers: [web.RTCIceServer(urls: [for (final url in relay.urls) url.toJS].toJS, username: relay.username, credential: relay.credential)].toJS,
      iceTransportPolicy: 'relay', bundlePolicy: 'max-bundle', rtcpMuxPolicy: 'require'));
    for (final track in microphone.getAudioTracks().toDart) {
      peer.addTrack(track, microphone);
    }
    peer.ontrack = ((web.RTCTrackEvent event) {
      final heard = _heard;
      if (heard == null) return;
      final streams = event.streams.toDart;
      heard.srcObject = streams.isEmpty ? web.MediaStream([event.track].toJS) : streams.first;
      heard.play().toDart.catchError((Object _) => null);
    }).toJS;
    peer.onconnectionstatechange = ((web.Event _) {
      if (_closed || _peer != peer) return;
      if (peer.connectionState == 'connected') onConnected?.call();
      if (peer.connectionState == 'failed') onBroken?.call();
    }).toJS;
    return peer;
  }

  Future<String> _said(web.RTCPeerConnection peer, Future<web.RTCSessionDescriptionInit> Function() words) async {
    final found = Completer<void>();
    Timer? others;
    void done() { if (!found.isCompleted) found.complete(); }
    peer.onicecandidate = ((web.RTCPeerConnectionIceEvent event) {
      final way = event.candidate;
      if (way == null) return done();
      if (way.candidate.contains(' typ relay')) others ??= Timer(relayOthers, done);
    }).toJS;
    try {
      final said = await words();
      await peer.setLocalDescription(web.RTCLocalSessionDescriptionInit(type: said.type, sdp: said.sdp)).toDart;
      await found.future.timeout(relaySearch, onTimeout: () {});
    } on Object {
      throw const VoiceLineProblem(VoiceLineTrouble.network);
    } finally { others?.cancel(); }
    final sdp = peer.localDescription?.sdp;
    if (_closed || !hasRelay(sdp)) throw const VoiceLineProblem(VoiceLineTrouble.network);
    return sdp!;
  }

  @override
  Future<String> offer(VoiceRelay relay) {
    final peer = _open(relay);
    return _said(peer, () async => (await peer.createOffer().toDart)!);
  }

  @override
  Future<String> answer(VoiceRelay relay, String offer) {
    final peer = _open(relay);
    return _said(peer, () async {
      await peer.setRemoteDescription(web.RTCSessionDescriptionInit(type: 'offer', sdp: lightVoice(offer))).toDart;
      return (await peer.createAnswer().toDart)!;
    });
  }

  @override
  Future<void> accept(String answer) async {
    try {
      await _peer?.setRemoteDescription(web.RTCSessionDescriptionInit(type: 'answer', sdp: lightVoice(answer))).toDart;
    } on Object {
      throw const VoiceLineProblem(VoiceLineTrouble.network);
    }
  }

  @override
  void mute(bool muted) {
    for (final track in _microphone?.getAudioTracks().toDart ?? const <web.MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
  }

  @override
  void waiting(bool on) {
    _again?.cancel();
    _again = null;
    if (!on || _closed) return;
    void beep() {
      try {
        final audio = _tone;
        if (audio == null || audio.state != 'running') return;
        final at = audio.currentTime + 0.05, sound = audio.createOscillator(), level = audio.createGain();
        sound.frequency.value = 425;
        level.gain.setValueAtTime(0.0001, at);
        level.gain.exponentialRampToValueAtTime(0.08, at + 0.03);
        level.gain.setValueAtTime(0.08, at + 1.2);
        level.gain.exponentialRampToValueAtTime(0.0001, at + 1.25);
        sound.connect(level);
        level.connect(audio.destination);
        sound.start(at);
        sound.stop(at + 1.3);
      } on Object { /* the card says that it rings */ }
    }
    beep();
    _again = Timer.periodic(const Duration(seconds: 4), (_) => beep());
  }

  void _silence() {
    for (final track in _microphone?.getTracks().toDart ?? const <web.MediaStreamTrack>[]) {
      track.stop();
    }
    _microphone = null;
  }

  @override
  Future<void> close() async {
    _closed = true;
    waiting(false);
    try {
      _silence();
      _peer?.close();
      _heard?.pause();
      _heard?.srcObject = null;
      _tone?.close();
      final lit = _lit;
      _lit = null;
      await lit?.release().toDart;
    } on Object { /* already gone */ }
    _peer = null;
    _heard = null;
    _tone = null;
  }
}
