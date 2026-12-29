import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/providers/messaging_provider.dart';

void main() {
  group('Messaging Models & Attachment/Alignment Parsing Tests', () {
    test('MessageItem parses is_me, sender_email, image attachment metadata & size', () {
      final msg = MessageItem.fromJson({
        'id': 'm-1',
        'sender_id': '4fb04008-db17-4a1b-b0e2-a68040cccfc8',
        'is_me': true,
        'content': 'Photo attached',
        'attachment_url': 'https://cdn.shamiit.com/avatars/photo.png',
        'file_name': 'ChatGPT Image.png',
        'file_size': 3079168,
        'message_type': 'image',
        'is_read': true,
        'created_at': '2026-12-29T17:20:00Z',
        'profiles': {
          'full_name': 'King Upadhyay',
          'email': 'king@shamiit.com',
          'role': 'platform_super_admin',
        },
      });

      expect(msg.isMe, isTrue);
      expect(msg.senderEmail, 'king@shamiit.com');
      expect(msg.messageType, 'image');
      expect(msg.fileName, 'ChatGPT Image.png');
      expect(msg.fileSize, 3079168);
      expect(msg.attachmentUrl, 'https://cdn.shamiit.com/avatars/photo.png');
    });

    test('ChatConversation parses peer_id and unread_count safely', () {
      final conv = ChatConversation.fromJson({
        'id': 'thread-1',
        'peer_id': 'peer-1',
        'name': 'Naresh Upadhyay',
        'type': 'direct',
        'last_message': '📎 photo.png',
        'last_message_time': '2026-12-29T17:20:00Z',
        'unread_count': 2,
        'email': 'owner@shamiit.com',
      });

      expect(conv.id, 'thread-1');
      expect(conv.peerId, 'peer-1');
      expect(conv.unreadCount, 2);
      expect(conv.lastMessage, '📎 photo.png');
    });
  });
}
