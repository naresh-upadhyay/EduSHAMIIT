import 'dart:io';

import 'package:edu_shamiit_core/providers/messaging_provider.dart';
import 'package:edu_shamiit_core/screens/messaging/messaging_screen.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback = (cert, host, port) => true;
  }
}

class _PaginatedReplyMessagingNotifier extends MessagingNotifier {
  final List<MessageItem> _initialHistory;
  final List<MessageItem> _olderPage;
  bool _loadedOlder = false;
  int loadOlderCalls = 0;

  _PaginatedReplyMessagingNotifier(
    super.api,
    this._initialHistory, {
    List<MessageItem> olderPage = const [],
  }) : _olderPage = olderPage;

  @override
  Future<void> fetchMessages({bool useCache = true}) async {
    state = state.copyWith(
      isLoading: false,
      conversations: [
        ChatConversation(
          id: 'conv-1',
          name: 'Saksham',
          role: 'staff',
          phone: '',
          email: 'saksham@edushamiit.com',
          type: 'direct',
          lastMessage: _initialHistory.last.content,
          lastMessageTime: DateTime.now(),
          unreadCount: 0,
        ),
      ],
    );
  }

  @override
  Future<void> fetchChatHistory(
    String chatId, {
    bool refreshConversations = true,
    int limit = 50,
  }) async {
    state = state.copyWith(
      isLoading: false,
      activeChatId: chatId,
      chatHistory: _initialHistory,
      hasMoreHistory: _olderPage.isNotEmpty && !_loadedOlder,
      nextBefore: _initialHistory.isNotEmpty
          ? _initialHistory.first.createdAt.toUtc().toIso8601String()
          : null,
    );
  }

  @override
  Future<void> loadOlderMessages(String chatId, {int limit = 50}) async {
    if (_loadedOlder || _olderPage.isEmpty) return;
    loadOlderCalls++;
    _loadedOlder = true;
    state = state.copyWith(
      isLoadingMore: false,
      hasMoreHistory: false,
      chatHistory: [..._olderPage, ...state.chatHistory],
    );
  }

  @override
  Future<Map<String, dynamic>?> fetchContactDetails(String contactId) async =>
      null;

  @override
  Future<List<Map<String, dynamic>>> searchUsers(String query) async => [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = _TestHttpOverrides();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.isPlatformMode = true;
    ApiService.platformUser = {
      'id': 'u-me',
      'full_name': 'Naresh Upadhyay',
      'role': 'platform_owner',
      'email': 'owner@edushamiit.com',
    };
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    ApiService.platformUser = null;
  });

  group('Messaging Reply Scroll Precision Tests (edu_shamiit_core)', () {
    testWidgets(
      'Clicking reply to a mid-chat variable-height message scrolls precisely into viewport',
      (tester) async {
        final now = DateTime.now();
        final history = List<MessageItem>.generate(60, (i) {
          if (i == 14) {
            return MessageItem(
              id: 'msg-15',
              senderId: 'conv-1',
              senderName: 'Saksham',
              messageType: 'announcement',
              content:
                  'TARGET_ANNOUNCEMENT_15_UNIQUE\nAnnouncement Line 2\nAnnouncement Line 3\nAnnouncement Line 4\nAnnouncement Line 5',
              createdAt: now.subtract(Duration(minutes: 90 - i)),
              isRead: true,
            );
          }
          if (i == 59) {
            return MessageItem(
              id: 'msg-60',
              senderId: 'u-me',
              senderName: 'Naresh',
              content: 'Reply body referencing the target announcement above',
              replyToId: 'msg-15',
              createdAt: now.subtract(Duration(minutes: 90 - i)),
              isRead: true,
            );
          }
          if (i < 10) {
            return MessageItem(
              id: 'msg-${i + 1}',
              senderId: i.isEven ? 'conv-1' : 'u-me',
              senderName: i.isEven ? 'Saksham' : 'Naresh',
              content:
                  'Tall block #${i + 1}\nL2\nL3\nL4\nL5\nL6\nL7\nL8\nL9\nL10',
              createdAt: now.subtract(Duration(minutes: 90 - i)),
              isRead: true,
            );
          }
          if (i >= 11 && i <= 13) {
            return MessageItem(
              id: 'msg-${i + 1}',
              senderId: 'conv-1',
              senderName: 'Saksham',
              messageType: 'call_log',
              content: 'Missed voice call #${i + 1}',
              createdAt: now.subtract(Duration(minutes: 90 - i)),
              isRead: true,
            );
          }
          return MessageItem(
            id: 'msg-${i + 1}',
            senderId: i.isEven ? 'conv-1' : 'u-me',
            senderName: i.isEven ? 'Saksham' : 'Naresh',
            content: 'Short msg #${i + 1}',
            createdAt: now.subtract(Duration(minutes: 90 - i)),
            isRead: true,
          );
        });

        await tester.binding.setSurfaceSize(const Size(1440, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              messagingProvider.overrideWith(
                (ref) => _PaginatedReplyMessagingNotifier(ApiService(), history),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: MessagingScreen(
                  role: 'platform_owner',
                  initialChatId: 'conv-1',
                ),
              ),
            ),
          ),
        );
        for (int p = 0; p < 6; p++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        final listFinder = find.byWidgetPredicate(
          (w) => w is ListView && w.controller != null,
        );
        expect(listFinder, findsOneWidget);
        final listCtrl = tester.widget<ListView>(listFinder).controller!;
        listCtrl.jumpTo(listCtrl.position.maxScrollExtent);
        await tester.pump(const Duration(milliseconds: 150));

        final quotedTap = find.textContaining('TARGET_ANNOUNCEMENT_15_UNIQUE').last;
        await tester.ensureVisible(quotedTap);
        await tester.tap(quotedTap);

        for (int p = 0; p < 30; p++) {
          await tester.pump(const Duration(milliseconds: 80));
        }

        final listRect = tester.getRect(listFinder);
        final targetText = find.textContaining('Announcement Line 5');
        expect(targetText, findsOneWidget);
        final targetRect = tester.getRect(targetText);
        expect(targetRect.top >= listRect.top - 4, isTrue,
            reason: 'Target top (${targetRect.top}) should be inside list top (${listRect.top})');
        expect(targetRect.bottom <= listRect.bottom + 4, isTrue,
            reason: 'Target bottom (${targetRect.bottom}) should be inside list bottom (${listRect.bottom})');
      },
    );

    testWidgets(
      'Clicking reply to a paginated older message loads older page and scrolls accurately into viewport',
      (tester) async {
        final now = DateTime.now();
        final olderPage = List<MessageItem>.generate(20, (i) {
          if (i == 4) {
            return MessageItem(
              id: 'msg-older-5',
              senderId: 'conv-1',
              senderName: 'Saksham',
              content: 'OLDER_PAGE_TARGET_5\nSecond detail line for target 5',
              createdAt: now.subtract(Duration(minutes: 120 - i)),
              isRead: true,
            );
          }
          return MessageItem(
            id: 'msg-older-${i + 1}',
            senderId: i.isEven ? 'conv-1' : 'u-me',
            senderName: i.isEven ? 'Saksham' : 'Naresh',
            content: 'Older history entry #${i + 1}\nExtra line A\nExtra line B',
            createdAt: now.subtract(Duration(minutes: 120 - i)),
            isRead: true,
          );
        });

        final recentPage = List<MessageItem>.generate(35, (i) {
          final isLast = i == 34;
          return MessageItem(
            id: 'msg-recent-${i + 1}',
            senderId: isLast ? 'u-me' : 'conv-1',
            senderName: isLast ? 'Naresh' : 'Saksham',
            content: isLast
                ? 'Following up on that older note'
                : 'Recent entry #${i + 1}',
            replyToId: isLast ? 'msg-older-5' : null,
            createdAt: now.subtract(Duration(minutes: 40 - i)),
            isRead: true,
          );
        });

        final notifier = _PaginatedReplyMessagingNotifier(
          ApiService(),
          recentPage,
          olderPage: olderPage,
        );

        await tester.binding.setSurfaceSize(const Size(1440, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              messagingProvider.overrideWith((ref) => notifier),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: MessagingScreen(
                  role: 'platform_owner',
                  initialChatId: 'conv-1',
                ),
              ),
            ),
          ),
        );
        for (int p = 0; p < 6; p++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        final listFinder = find.byWidgetPredicate(
          (w) => w is ListView && w.controller != null,
        );
        final listCtrl = tester.widget<ListView>(listFinder).controller!;
        listCtrl.jumpTo(listCtrl.position.maxScrollExtent);
        await tester.pump(const Duration(milliseconds: 150));

        final quotedFallback = find.text('Replied message');
        expect(quotedFallback, findsOneWidget);
        await tester.ensureVisible(quotedFallback);
        await tester.tap(quotedFallback);

        for (int p = 0; p < 35; p++) {
          await tester.pump(const Duration(milliseconds: 80));
        }

        expect(notifier.loadOlderCalls, 1);
        final listRect = tester.getRect(listFinder);
        final targetText = find.textContaining('Second detail line for target 5');
        expect(targetText, findsOneWidget);
        final targetRect = tester.getRect(targetText);
        expect(targetRect.top >= listRect.top - 4, isTrue);
        expect(targetRect.bottom <= listRect.bottom + 4, isTrue);
      },
    );
  });
}
