import 'package:edu_shamiit_core/providers/messaging_provider.dart';
import 'package:edu_shamiit_core/screens/messaging/messaging_screen.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestMessagingNotifier extends MessagingNotifier {
  _TestMessagingNotifier(
    this._allMessages,
    this._conv, {
    int initialWindow = 45,
  })  : _initialWindow = initialWindow,
        super(ApiService());

  final List<MessageItem> _allMessages;
  final ChatConversation _conv;
  final int _initialWindow;

  @override
  Future<void> fetchBlockedUsers({bool force = false}) async {}

  @override
  Future<void> fetchMessages({bool useCache = true}) async {
    state = state.copyWith(
      isLoading: false,
      conversations: [_conv],
    );
  }

  @override
  Future<void> fetchChatHistory(
    String chatId, {
    bool refreshConversations = false,
    int limit = 50,
  }) async {
    final start = (_allMessages.length - _initialWindow).clamp(0, _allMessages.length);
    state = state.copyWith(
      isLoading: false,
      activeChatId: chatId,
      conversations: [_conv],
      chatHistory: _allMessages.sublist(start),
      hasMoreHistory: start > 0,
    );
  }

  @override
  Future<void> loadOlderMessages(String chatId, {int limit = 50}) async {
    state = state.copyWith(
      chatHistory: List<MessageItem>.from(_allMessages),
      hasMoreHistory: false,
    );
  }
}

void main() {
  testWidgets(
    'Clicking quoted reply scrolls to original message, unfocuses bottom controls, and stays anchored without auto-scrolling down',
    (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final baseTime = DateTime.utc(2027, 1, 1, 10, 0);
      const threadId = 'thread-test-1';
      final conv = ChatConversation(
        id: threadId,
        peerId: 'peer-2',
        name: 'Saksham',
        type: 'direct',
        lastMessage: 'kya issue ara',
        lastMessageTime: baseTime.add(const Duration(minutes: 60)),
        unreadCount: 0,
      );

      final messages = <MessageItem>[];
      for (int i = 1; i <= 60; i++) {
        final id = 'msg-$i';
        messages.add(
          MessageItem(
            id: id,
            senderId: i % 2 == 0 ? 'peer-2' : 'me-1',
            isMe: i % 2 != 0,
            senderName: i % 2 == 0 ? 'Saksham' : 'Naresh',
            content: i == 4
                ? 'ANNOUNCEMENT [Urgent]: testing'
                : (i == 59
                    ? 'hello testing'
                    : (i == 60
                        ? 'kya issue ara ab ye reconnecting media dikhra bs'
                        : 'Timeline message #$i with enough multi-line content to stretch vertical scroll height realistically inside the chat pane.')),
            messageType: i == 58 ? 'call_log' : 'text',
            replyToId: i == 59 ? 'msg-4' : null,
            createdAt: baseTime.add(Duration(minutes: i)),
            isRead: true,
          ),
        );
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            messagingProvider.overrideWith(
              (ref) => _TestMessagingNotifier(messages, conv, initialWindow: 30),
            ),
          ],
          child: const MaterialApp(
            home: SelectionArea(
              child: Scaffold(
                body: MessagingScreen(
                  initialChatId: threadId,
                  role: 'platform_owner',
                ),
              ),
            ),
          ),
        ),
      );

      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final timelineLV = tester
          .widgetList<ListView>(find.byType(ListView))
          .firstWhere((lv) => lv.controller != null);
      final controller = timelineLV.controller!;
      controller.jumpTo(controller.position.maxScrollExtent);
      await tester.pump();

      expect(find.byType(SelectableText), findsWidgets);
      expect(find.byType(SelectionContainer), findsWidgets);

      final composer = find.byType(TextField).last;
      await tester.tap(composer, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));

      final replyIcons = find.byIcon(Icons.reply_rounded);
      if (replyIcons.evaluate().isNotEmpty) {
        await tester.tap(replyIcons.last, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 50));
      }

      final quotedText = find.text('Replied message');
      expect(quotedText, findsOneWidget);
      await tester.tap(quotedText, kind: PointerDeviceKind.mouse);

      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle(const Duration(milliseconds: 600));

      expect(
        find.textContaining('ANNOUNCEMENT [Urgent]: testing', findRichText: true),
        findsAtLeastNWidgets(1),
      );

      final offsetAfterJump = controller.offset;
      expect(
        offsetAfterJump,
        lessThan(controller.position.maxScrollExtent - 500.0),
        reason: 'Expected viewport to jump up to msg-4 near top',
      );
      expect(
        FocusManager.instance.primaryFocus?.context?.widget,
        isNot(isA<EditableText>()),
      );

      for (int step = 0; step < 50; step++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          (controller.offset - offsetAfterJump).abs(),
          lessThan(5.0),
          reason:
              'Viewport drifted after ${(step + 1) * 100}ms: $offsetAfterJump -> ${controller.offset}',
        );
      }
    },
  );
}
