import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:web_rtc_client/video_call_page.dart';
import 'dart:convert';

const String kServerUrl = 'ws://141.95.52.40:9997/signal';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WebRTC P2P Chat',
      theme: ThemeData(primarySwatch: Colors.blue),
      home: const ChatPage(),
      debugShowCheckedModeBanner: false,
    );
  }
}

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  WebSocketChannel? _ws;
  RTCPeerConnection? _peer;
  RTCDataChannel? _data;
  bool _ready = false;

  String? _me;
  String? _other;

  final messageCtrl = TextEditingController();
  final messages = <String>[];

  final ice = {
    "iceServers": [
      {"urls": "stun:stun.l.google.com:19302"},
    ],
  };

  @override
  void dispose() {
    _ws?.sink.close();
    _peer?.close();
    messageCtrl.dispose();
    super.dispose();
  }

  /* ----------------------------------------------------------
     CONNECT (CHAT SESSION)
  ------------------------------------------------------------ */

  void _connect(String id) {
    if (_ws != null) return;

    _me = id;
    _other = id == "user_A" ? "user_B" : "user_A";

    final url = "$kServerUrl?userId=$id&session=chat";

    _ws = WebSocketChannel.connect(Uri.parse(url));

    _ws!.stream.listen(
      (msg) => _onSignal(jsonDecode(msg)),
      onError: (e) {
        debugPrint("WS Error: $e");
        _me = null;
        setState(() {});
      },
      onDone: () {
        debugPrint("WS Closed");
        _me = null;
        setState(() {});
      },
    );

    setState(() {});
  }

  void _send(Map<String, dynamic> m) {
    if (_ws == null) return;
    m["session"] = "chat"; // IMPORTANT
    debugPrint("CHAT SEND: ${jsonEncode(m)}");
    _ws!.sink.add(jsonEncode(m));
  }

  /* ----------------------------------------------------------
     SIGNALING HANDLER
  ------------------------------------------------------------ */

  void _onSignal(Map<String, dynamic> data) async {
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

  /* ----------------------------------------------------------
     CREATE PEER (CHAT)
  ------------------------------------------------------------ */

  Future<void> _makePeer() async {
    if (_peer != null) return;

    _peer = await createPeerConnection(ice);

    _peer!.onIceCandidate = (c) {
      _send({
        "type": "candidate",
        "from": _me,
        "to": _other,
        "payload": c.toMap(),
      });
    };

    _peer!.onDataChannel = (ch) {
      _data = ch;
      _setupData();
    };
  }

  Future<void> _onCandidate(dynamic c) async {
    await _peer?.addCandidate(
      RTCIceCandidate(c["candidate"], c["sdpMid"], c["sdpMLineIndex"]),
    );
  }

  /* ----------------------------------------------------------
     OFFER / ANSWER FLOW
  ------------------------------------------------------------ */

  Future<void> _createOffer() async {
    await _makePeer();

    _data = await _peer!.createDataChannel("chat", RTCDataChannelInit());
    _setupData();

    final offer = await _peer!.createOffer();
    await _peer!.setLocalDescription(offer);

    _send({
      "type": "offer",
      "from": _me,
      "to": _other,
      "payload": offer.toMap(),
    });
  }

  Future<void> _onOffer(Map<String, dynamic> offer) async {
    await _makePeer();

    await _peer!.setRemoteDescription(
      RTCSessionDescription(offer["sdp"], offer["type"]),
    );

    final ans = await _peer!.createAnswer();
    await _peer!.setLocalDescription(ans);

    _send({
      "type": "answer",
      "from": _me,
      "to": _other,
      "payload": ans.toMap(),
    });
  }

  Future<void> _onAnswer(Map<String, dynamic> ans) async {
    await _peer!.setRemoteDescription(
      RTCSessionDescription(ans["sdp"], ans["type"]),
    );
  }

  /* ----------------------------------------------------------
     DATA CHANNEL SETUP
  ------------------------------------------------------------ */

  void _setupData() {
    _data?.onDataChannelState = (s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) {
        setState(() => _ready = true);
      } else if (s == RTCDataChannelState.RTCDataChannelClosed) {
        setState(() => _ready = false);
      }
    };

    _data?.onMessage = (msg) {
      setState(() => messages.add("Peer: ${msg.text}"));
    };
  }

  void _sendMsg() {
    final t = messageCtrl.text.trim();
    if (t.isEmpty || _data == null) return;

    _data!.send(RTCDataChannelMessage(t));

    setState(() {
      messages.add("Me: $t");
      messageCtrl.clear();
    });
  }

  /* ----------------------------------------------------------
     UI
  ------------------------------------------------------------ */

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_me ?? "WebRTC P2P Chat"),
        actions: [
          if (_me != null)
            IconButton(
              icon: const Icon(Icons.videocam),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        VideoCallPage(myUserId: _me!, otherUserId: _other!),
                  ),
                );
              },
            ),
        ],
      ),

      body: Column(
        children: [
          if (_me == null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => _connect("user_A"),
                      child: const Text("Connect A"),
                    ),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => _connect("user_B"),
                      child: const Text("Connect B"),
                    ),
                  ),
                ],
              ),
            ),

          if (_me != null && !_ready)
            Container(
              width: double.infinity,
              color: Colors.yellow.shade700,
              padding: const EdgeInsets.all(8),
              child: Center(
                child: Text(
                  _me == "user_A"
                      ? "Waiting for User B..."
                      : "Tap button to start chat",
                ),
              ),
            ),

          if (_me == "user_B" && !_ready)
            Padding(
              padding: const EdgeInsets.all(16),
              child: ElevatedButton(
                onPressed: _createOffer,
                child: const Text("Start Chat"),
              ),
            ),

          Expanded(
            child: ListView.builder(
              itemCount: messages.length,
              padding: const EdgeInsets.all(16),
              itemBuilder: (_, i) {
                final m = messages[i];
                final isMe = m.startsWith("Me:");
                return Align(
                  alignment: isMe
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: isMe ? Colors.blue[200] : Colors.grey[300],
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      m.replaceFirst("Me: ", "").replaceFirst("Peer: ", ""),
                    ),
                  ),
                );
              },
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: messageCtrl,
                    enabled: _ready,
                    decoration: InputDecoration(
                      hintText: "Message...",
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.send),
                  onPressed: _ready ? _sendMsg : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
