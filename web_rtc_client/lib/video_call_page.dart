import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'dart:convert';

class VideoCallPage extends StatefulWidget {
  final String myUserId;
  final String otherUserId;

  const VideoCallPage({
    super.key,
    required this.myUserId,
    required this.otherUserId,
  });

  @override
  State<VideoCallPage> createState() => _VideoCallPageState();
}

class _VideoCallPageState extends State<VideoCallPage> {
  // WebRTC
  RTCPeerConnection? _peer;
  MediaStream? _local;
  MediaStream? _remote;

  final _localRenderer = RTCVideoRenderer();
  final _remoteRenderer = RTCVideoRenderer();

  // WS
  WebSocketChannel? _ws;

  // Controls
  bool _mic = true;
  bool _cam = true;

  // WebRTC collision-handling flags
  bool isPolite = false;
  bool makingOffer = false;
  bool ignoreOffer = false;

  final Map<String, dynamic> _iceServers = {
    "iceServers": [
      {"urls": "stun:stun.l.google.com:19302"},
    ],
  };

  @override
  void initState() {
    super.initState();

    _localRenderer.initialize();
    _remoteRenderer.initialize();

    // Polite = user_B, Impolite = user_A
    isPolite = widget.myUserId == "user_B";

    // CONNECT TO SAME SIGNAL ENDPOINT BUT WITH SESSION=video
    _ws = WebSocketChannel.connect(
      Uri.parse(
        "ws://141.95.52.40:9997/signal?userId=${widget.myUserId}&session=video",
      ),
    );

    // ONE listener only
    _ws!.stream.listen(_onSignal);

    // Auto start call
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _start();
    });
  }

  @override
  void dispose() {
    _localRenderer.dispose();
    _remoteRenderer.dispose();
    _local?.dispose();
    _peer?.close();
    _ws?.sink.close();
    super.dispose();
  }

  // -------------------------------------------------------
  // SEND SIGNAL
  // -------------------------------------------------------
  void _send(Map<String, dynamic> data) {
    data["from"] = widget.myUserId;
    data["to"] = widget.otherUserId;
    data["session"] = "video";
    _ws?.sink.add(jsonEncode(data));
  }

  // -------------------------------------------------------
  // SIGNAL RECEIVED
  // -------------------------------------------------------
  void _onSignal(dynamic msg) async {
    final data = jsonDecode(msg);

    if (data["to"] != widget.myUserId) return;
    final type = data["type"];
    final payload = data["payload"];

    switch (type) {
      case "offer":
        await _onOffer(payload);
        break;

      case "answer":
        await _onAnswer(payload);
        break;

      case "candidate":
        await _onCandidate(payload);
        break;
    }
  }

  // -------------------------------------------------------
  // START CALL
  // -------------------------------------------------------
  Future<void> _start() async {
    await _createPeer();
    await _createLocal();
    await _addTracks();

    // Only impolite side auto-offers
    if (!isPolite) {
      await _makeOffer();
    }
  }

  // -------------------------------------------------------
  // CREATE PEER
  // -------------------------------------------------------
  Future<void> _createPeer() async {
    _peer = await createPeerConnection(_iceServers);

    _peer!.onIceCandidate = (c) {
      _send({"type": "candidate", "payload": c.toMap()});
    };

    _peer!.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        _remote = event.streams.first;
        setState(() => _remoteRenderer.srcObject = _remote);
      }
    };
  }

  // -------------------------------------------------------
  // CREATE LOCAL STREAM
  // -------------------------------------------------------
  Future<void> _createLocal() async {
    _local = await navigator.mediaDevices.getUserMedia({
      "audio": true,
      "video": {"facingMode": "user"},
    });

    setState(() => _localRenderer.srcObject = _local);
  }

  // -------------------------------------------------------
  // ADD TRACKS
  // -------------------------------------------------------
  Future<void> _addTracks() async {
    for (var t in _local!.getTracks()) {
      await _peer!.addTrack(t, _local!);
    }
  }

  // -------------------------------------------------------
  // OFFER / ANSWER / CANDIDATE
  // -------------------------------------------------------

  Future<void> _makeOffer() async {
    makingOffer = true;

    final offer = await _peer!.createOffer();
    await _peer!.setLocalDescription(offer);

    makingOffer = false;

    _send({"type": "offer", "payload": offer.toMap()});
  }

  Future<void> _onOffer(Map<String, dynamic> offer) async {
    final desc = RTCSessionDescription(offer["sdp"], offer["type"]);

    final stable =
        _peer!.signalingState == RTCSignalingState.RTCSignalingStateStable;

    final readyForOffer = stable || !makingOffer;

    ignoreOffer = !readyForOffer && !isPolite;
    if (ignoreOffer) return;

    if (!readyForOffer) {
      await _peer!.setLocalDescription(RTCSessionDescription("", "rollback"));
    }

    await _peer!.setRemoteDescription(desc);

    final answer = await _peer!.createAnswer();
    await _peer!.setLocalDescription(answer);

    _send({"type": "answer", "payload": answer.toMap()});
  }

  Future<void> _onAnswer(Map<String, dynamic> ans) async {
    final desc = RTCSessionDescription(ans["sdp"], ans["type"]);
    await _peer!.setRemoteDescription(desc);
  }

  Future<void> _onCandidate(Map<String, dynamic> c) async {
    await _peer!.addCandidate(
      RTCIceCandidate(c["candidate"], c["sdpMid"], c["sdpMLineIndex"]),
    );
  }

  // -------------------------------------------------------
  // TOGGLES
  // -------------------------------------------------------
  void _toggleMic() {
    _mic = !_mic;
    _local?.getAudioTracks().forEach((t) => t.enabled = _mic);
    setState(() {});
  }

  void _toggleCam() {
    _cam = !_cam;
    _local?.getVideoTracks().forEach((t) => t.enabled = _cam);
    setState(() {});
  }

  // -------------------------------------------------------
  // UI
  // -------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text("Video Call (${widget.myUserId})")),
      body: Stack(
        children: [
          Positioned.fill(
            child: _remoteRenderer.srcObject == null
                ? Center(
                    child: Text(
                      "Waiting for remote video...",
                      style: TextStyle(color: Colors.white70),
                    ),
                  )
                : RTCVideoView(
                    _remoteRenderer,
                    objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                  ),
          ),

          Positioned(
            right: 16,
            top: 60,
            width: 120,
            height: 160,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: RTCVideoView(
                _localRenderer,
                mirror: true,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
              ),
            ),
          ),

          Positioned(
            bottom: 28,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                CircleAvatar(
                  backgroundColor: Colors.white,
                  radius: 28,
                  child: IconButton(
                    icon: Icon(
                      _mic ? Icons.mic : Icons.mic_off,
                      color: Colors.black,
                    ),
                    onPressed: _toggleMic,
                  ),
                ),
                CircleAvatar(
                  backgroundColor: Colors.red,
                  radius: 34,
                  child: IconButton(
                    icon: Icon(Icons.call_end, color: Colors.white),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                CircleAvatar(
                  backgroundColor: Colors.white,
                  radius: 28,
                  child: IconButton(
                    icon: Icon(
                      _cam ? Icons.videocam : Icons.videocam_off,
                      color: Colors.black,
                    ),
                    onPressed: _toggleCam,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
