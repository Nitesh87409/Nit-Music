import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:musify/utilities/flutter_bottom_sheet.dart';

void main() {
  testWidgets(
    'showCustomBottomSheet covers root shell and closeCurrentBottomSheet never pops GoRouter shell',
    (tester) async {
      final rootKey = GlobalKey<NavigatorState>();
      final settingsKey = GlobalKey<NavigatorState>();
      var listenTabTapCount = 0;

      final router = GoRouter(
        navigatorKey: rootKey,
        initialLocation: '/settings',
        routes: [
          StatefulShellRoute.indexedStack(
            parentNavigatorKey: rootKey,
            branches: [
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: '/listen',
                    builder: (_, _) => const Center(child: Text('Listen Tab')),
                  ),
                ],
              ),
              StatefulShellBranch(
                navigatorKey: settingsKey,
                routes: [
                  GoRoute(
                    path: '/settings',
                    builder: (context, _) => Center(
                      child: ElevatedButton(
                        onPressed: () {
                          showCustomBottomSheet(
                            context,
                            const Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('Sheet Body'),
                            ),
                          );
                        },
                        child: const Text('Open Sheet'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            builder: (context, state, shell) {
              return Scaffold(
                body: shell,
                bottomNavigationBar: NavigationBar(
                  selectedIndex: shell.currentIndex,
                  onDestinationSelected: (idx) {
                    if (idx == 0) listenTabTapCount++;
                    closeCurrentBottomSheet();
                    shell.goBranch(idx);
                  },
                  destinations: const [
                    NavigationDestination(
                      icon: Icon(Icons.play_arrow),
                      label: 'Listen',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.settings),
                      label: 'Settings',
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      );

      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();

      // Open modal sheet from inside the nested Settings branch.
      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();
      expect(find.text('Sheet Body'), findsOneWidget);

      // Modal barrier on rootNavigator blocks stray taps to the bottom nav bar.
      await tester.tap(find.text('Listen'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(listenTabTapCount, 0);
      expect(find.text('Settings'), findsOneWidget);

      // Even if closeCurrentBottomSheet() is triggered repeatedly (e.g. programmatically
      // or during dismissal), it only closes the sheet and never pops the root shell.
      closeCurrentBottomSheet();
      await tester.pump();
      closeCurrentBottomSheet();
      await tester.pumpAndSettle();

      expect(find.text('Sheet Body'), findsNothing);
      expect(find.text('Open Sheet'), findsOneWidget);
      expect(rootKey.currentState?.canPop(), isFalse);
    },
  );

  testWidgets(
    'popActiveRouteSafely ignores rapid duplicate pops and never empties Navigator',
    (tester) async {
      final tabKey = GlobalKey<NavigatorState>();
      late BuildContext pushedContext;

      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: tabKey,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (rootContext) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(rootContext).push(
                      MaterialPageRoute<void>(
                        builder: (ctx) {
                          pushedContext = ctx;
                          return Center(
                            child: ElevatedButton(
                              onPressed: () => popActiveRouteSafely(ctx),
                              child: const Text('Back Arrow'),
                            ),
                          );
                        },
                      ),
                    );
                  },
                  child: const Text('Push Detail'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Push Detail'));
      await tester.pumpAndSettle();
      expect(find.text('Back Arrow'), findsOneWidget);

      // Simulate rapid double-tap during reverse transition: second pop must be a no-op.
      popActiveRouteSafely(pushedContext);
      popActiveRouteSafely(pushedContext);
      await tester.pumpAndSettle();

      expect(find.text('Push Detail'), findsOneWidget);
      expect(tabKey.currentState?.canPop(), isFalse);
    },
  );
}
