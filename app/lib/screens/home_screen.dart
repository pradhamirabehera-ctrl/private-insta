import 'package:flutter/material.dart';

import '../api.dart';
import '../features/chat/realtime_api.dart';
import '../features/chat/socket_service.dart';
import '../features/explore/explore_screen.dart';
import '../features/live/live_screen.dart';
import '../features/reels/reels_screen.dart';
import '../features/shop/shop_screen.dart';
import 'create_post_screen.dart';
import 'feed_screen.dart';
import 'profile_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.api, required this.themeMode});

  static const String routeName = '/home';

  final ApiClient api;

  /// App-wide theme mode, passed through to [ProfileScreen]'s Appearance
  /// setting. See `main.dart`.
  final ValueNotifier<ThemeMode> themeMode;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  /// Phase 3 realtime clients, shared by the Feed (stories bar +
  /// notification badge), Chat and Notifications screens so there is a
  /// single Socket.io connection per app session.
  late final RealtimeApi _realtime;
  late final SocketService _socket;

  @override
  void initState() {
    super.initState();
    _realtime = RealtimeApi(widget.api);
    _socket = SocketService();
    // AuthGate only shows HomeScreen when a token is stored, so the
    // socket can connect immediately; it stays connected for the session
    // and is torn down in dispose() (e.g. on logout).
    if (widget.api.token.isNotEmpty) _socket.connect(widget.api.token);
  }

  @override
  void dispose() {
    _socket.disconnect();
    super.dispose();
  }

  void _onTab(int index) => setState(() => _index = index);

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      FeedScreen(api: widget.api, realtime: _realtime, socket: _socket),
      ExploreScreen(api: widget.api),
      ReelsScreen(api: widget.api),
      LiveListScreen(api: widget.api),
      CreatePostScreen(api: widget.api, onPosted: () => _onTab(0)),
      ShopTabScreen(api: widget.api),
      ProfileScreen(api: widget.api, themeMode: widget.themeMode),
    ];
    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _index,
        onTap: _onTab,
        type: BottomNavigationBarType.fixed,
        // Seven tabs: keep labels small so they fit.
        selectedFontSize: 11,
        unselectedFontSize: 10,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Feed'),
          BottomNavigationBarItem(icon: Icon(Icons.explore), label: 'Explore'),
          BottomNavigationBarItem(icon: Icon(Icons.movie), label: 'Reels'),
          BottomNavigationBarItem(icon: Icon(Icons.live_tv), label: 'Live'),
          BottomNavigationBarItem(icon: Icon(Icons.add_box_outlined), label: 'Create'),
          BottomNavigationBarItem(icon: Icon(Icons.shopping_bag), label: 'Shop'),
          BottomNavigationBarItem(icon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}
