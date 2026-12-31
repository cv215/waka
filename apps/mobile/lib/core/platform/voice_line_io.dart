import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'voice_line_base.dart';

VoiceLine openVoiceLine() => PhoneVoiceLine();

/// The Android app: flutter_webrtc carries the voice; MainActivity.kt gives the waiting tone and looks after the screen.
class PhoneVoiceLine extends VoiceLine {
  static const channel = MethodChannel('ouimoon/call');
  rtc.MediaStream? _microphone;
  rtc.RTCPeerConnection? _peer;
  bool _closed = false;

  static void _tell(String method, [Object? value]) {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    unawaited(channel.invokeMethod<void>(method, value).catchError((Object _) {}));
  }

  @override
  bool get hasSpeaker => true;

  @override
  Future<void> open() async {
    try {
      _microphone = await rtc.navigator.mediaDevices.getUserMedia({
        'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
        'video': false,
      });
    } on Object catch (error) {
      throw VoiceLineProblem.ofMicrophone(error);
    }
    if (_closed) return _silence();
    _tell('screen', {'on': true, 'ear': false});
  }

  Future<rtc.RTCPeerConnection> _open(VoiceRelay relay) async {
    final microphone = _microphone;
    if (_closed || microphone == null) throw const VoiceLineProblem(VoiceLineTrouble.network);
    try {
      final peer = _peer = await rtc.createPeerConnection({
        'iceServers': [{'urls': relay.urls, 'username': relay.username, 'credential': relay.credential}],
        'iceTransportPolicy': 'relay', 'bundlePolicy': 'max-bundle', 'rtcpMuxPolicy': 'require', 'sdpSemantics': 'unified-plan',
      });
      // Hung up meanwhile: close() saw no line yet.
      if (_closed) { await peer.close(); await peer.dispose(); _peer = null; throw StateError('closed'); }
      for (final track in microphone.getAudioTracks()) {
        await peer.addTrack(track, microphone);
      }
      peer.onConnectionState = (state) {
        if (_closed || _peer != peer) return;
        if (state == rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected) onConnected?.call();
        if (state == rtc.RTCPeerConnectionState.RTCPeerConnectionStateFailed) onBroken?.call();
      };
      return peer;
    } on Object {
      throw const VoiceLineProblem(VoiceLineTrouble.network);
    }
  }

  Future<String> _said(rtc.RTCPeerConnection peer, Future<rtc.RTCSessionDescription> Function() words) async {
    final found = Completer<void>();
    Timer? others;
    void done() { if (!found.isCompleted) found.complete(); }
    peer.onIceCandidate = (way) {
      if (way.candidate?.contains(' typ relay') ?? false) others ??= Timer(relayOthers, done);
    };
    peer.onIceGatheringState = (state) {
      if (state == rtc.RTCIceGatheringState.RTCIceGatheringStateComplete) done();
    };
    String? sdp;
    try {
      await peer.setLocalDescription(await words());
      await found.future.timeout(relaySearch, onTimeout: () {});
      sdp = (await peer.getLocalDescription())?.sdp;
    } on Object {
      throw const VoiceLineProblem(VoiceLineTrouble.network);
    } finally { others?.cancel(); }
    if (_closed || !hasRelay(sdp)) throw const VoiceLineProblem(VoiceLineTrouble.network);
    return sdp!;
  }

  @override
  Future<String> offer(VoiceRelay relay) async {
    final peer = await _open(relay);
    return _said(peer, () => peer.createOffer({}));
  }

  @override
  Future<String> answer(VoiceRelay relay, String offer) async {
    final peer = await _open(relay);
    return _said(peer, () async {
      await peer.setRemoteDescription(rtc.RTCSessionDescription(lightVoice(offer), 'offer'));
      return peer.createAnswer({});
    });
  }

  @override
  Future<void> accept(String answer) async {
    try {
      await _peer?.setRemoteDescription(rtc.RTCSessionDescription(lightVoice(answer), 'answer'));
    } on Object {
      throw const VoiceLineProblem(VoiceLineTrouble.network);
    }
  }

  @override
  void mute(bool muted) {
    for (final track in _microphone?.getAudioTracks() ?? const <rtc.MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
  }

  @override
  void speaker(bool on) {
    // A headset the app may use keeps the voice (Bluetooth would need a permission that Ouimoon does not ask for).
    unawaited((on ? rtc.Helper.setSpeakerphoneOnButPreferBluetooth() : rtc.Helper.setSpeakerphoneOn(false)).catchError((Object _) {}));
    // Against the ear, the cheek must not touch the buttons: the screen goes dark there, and only there.
    _tell('screen', {'on': true, 'ear': !on});
  }

  @override
  void waiting(bool on) => _tell('waiting', on);

  void _silence() {
    final microphone = _microphone;
    _microphone = null;
    if (microphone == null) return;
    for (final track in microphone.getTracks()) {
      unawaited(track.stop().catchError((Object _) {}));
    }
    unawaited(microphone.dispose().catchError((Object _) {}));
  }

  @override
  Future<void> close() async {
    _closed = true;
    _tell('waiting', false);
    _tell('screen', {'on': false, 'ear': false});
    final peer = _peer;
    _peer = null;
    try {
      _silence();
      await peer?.close();
      await peer?.dispose();
      if (defaultTargetPlatform == TargetPlatform.android) await rtc.Helper.clearAndroidCommunicationDevice();
    } on Object { /* already gone */ }
  }
}
