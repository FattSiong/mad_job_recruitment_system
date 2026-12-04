// Community & chat: feed filters, post parsing, labels, chat previews, private files.
// Run: flutter test test/community_chat_logic_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/core/utils/storage_url_helper.dart';
import 'package:mad_job_recruitment_system/models/chat_room_model.dart';
import 'package:mad_job_recruitment_system/models/feed_post_model.dart';
import 'package:mad_job_recruitment_system/models/message_model.dart';
import 'package:mad_job_recruitment_system/models/post_comment_model.dart';
import 'package:mad_job_recruitment_system/models/post_filter.dart';
import 'package:mad_job_recruitment_system/models/post_topic.dart';
import 'package:mad_job_recruitment_system/modules/chat/chat_formatters.dart';
import 'package:mad_job_recruitment_system/modules/community_hub/community_formatters.dart';

const author = ChatParticipant(userID: 'u1', displayName: 'mei lin', role: 'job_seeker');

MessageModel message({String sender = 'me', String content = 'Hello', String? type, bool deleted = false}) =>
    MessageModel(
      messageID: 'm1',
      roomID: 'r1',
      senderID: sender,
      content: content,
      isRead: false,
      sentAt: DateTime.now(),
      mediaType: type,
      isDeleted: deleted,
    );

void main() {
  group('CF - community feed filters', () {
    test('CF-01 no filter is not "active"; a topic or search is', () {
      expect(PostFilter.none.isActive, isFalse);
      expect(PostFilter.none.copyWith(search: '   ').isActive, isFalse);
      expect(PostFilter.none.copyWith(topic: PostTopic.hiring).isActive, isTrue);
    });
    test('CF-02 filter sheet badge counts only the sheet options', () {
      final f = PostFilter.none.copyWith(
        topic: PostTopic.hiring,
        sort: PostSort.mostLiked,
        media: PostMediaFilter.pdfs,
      );
      expect(f.sheetCount, 2);
      expect(f.copyWith(allTopics: true).topic, isNull);
      expect(f.copyWith(allTopics: true).sort, PostSort.mostLiked); // other options kept
    });
    test('CF-03 database parameters for the search function', () {
      final now = DateTime.utc(2026, 11, 9, 12);
      final p = const PostFilter(
        search: '  flutter ',
        topic: PostTopic.jobTips,
        sort: PostSort.mostDiscussed,
        postedBy: PostAuthorFilter.employers,
        date: PostDateRange.pastWeek,
        media: PostMediaFilter.photos,
      ).toParams(limit: 15, offset: 30, now: now);
      expect(p, {
        'p_search': 'flutter',
        'p_author_role': 'employer',
        'p_topic': 'job_tips',
        'p_since': '2026-11-02T12:00:00.000Z',
        'p_media': 'image',
        'p_sort': 'most_discussed',
        'p_limit': 15,
        'p_offset': 30,
      });
      expect(PostFilter.none.toParams(limit: 15, offset: 0)['p_search'], isNull);
    });
    test('CF-04 "Today" starts at local midnight', () {
      expect(PostDateRange.today.since(DateTime(2026, 11, 9, 15, 30)), DateTime(2026, 11, 9));
      expect(PostDateRange.anyTime.since(DateTime.now()), isNull);
    });
    test('CF-05 same filter with extra spaces in search counts as unchanged (no reload)', () {
      expect(const PostFilter(search: 'tips '), const PostFilter(search: 'tips'));
      expect(const PostFilter(search: 'tips').hashCode, const PostFilter(search: 'tips ').hashCode);
    });
    test('CF-06 old posts without a topic show as General', () {
      expect(PostTopic.fromValue(null), PostTopic.general);
      expect(PostTopic.fromValue('nonsense'), PostTopic.general);
      expect(PostTopic.fromValue('career_advice'), PostTopic.careerAdvice);
    });
  });

  group('CP - community post', () {
    Map<String, dynamic> post({String status = 'active', String? media}) => {
          'postID': 'p1',
          'authorID': 'u1',
          'content': 'Tips',
          'mediaURL': media,
          'status': status,
          'topic': 'job_tips',
          'createdAt': '2026-11-09T01:00:00Z',
          'PostLike': [{'userID': 'me'}, {'userID': 'u2'}],
          'SavedPost': <dynamic>[],
          'PostComment': [{'status': 'active'}, {'status': 'deleted'}, <String, dynamic>{}],
        };
    test('CP-01 counts likes, saves and comments (not admin-removed ones)', () {
      final p = FeedPostModel.fromJson(post(), currentUserID: 'me', author: author);
      expect(p.likeCount, 2);
      expect(p.commentCount, 2);
      expect(p.isLiked, isTrue);
      expect(p.isSaved, isFalse);
      expect(p.topic, PostTopic.jobTips);
      expect(p.isOwnedBy('u1'), isTrue);
    });
    test('CP-02 attachment type and file name', () {
      final pdf = FeedPostModel.fromJson(
        post(media: 'https://x.supabase.co/storage/v1/object/public/community/1730000000000_My%20Report.PDF'),
        currentUserID: 'me', author: author);
      expect(pdf.isPdf, isTrue);
      expect(pdf.isImage, isFalse);
      expect(pdf.mediaFileName, 'My Report.PDF');
      final img = FeedPostModel.fromJson(post(media: 'https://x/p/photo.JPG?token=abc'), currentUserID: 'me', author: author);
      expect(img.isImage, isTrue);
    });
    test('CP-03 post removed by an admin', () {
      expect(FeedPostModel.fromJson(post(status: 'deleted'), currentUserID: 'me', author: author).isRemoved, isTrue);
    });
    test('CP-05 drafts and the Edited label', () {
      final plain = FeedPostModel.fromJson(post(), currentUserID: 'me', author: author);
      expect(plain.isDraft, isFalse);
      expect(plain.isEdited, isFalse);
      expect(plain.isInteractive, isTrue);

      final edited = FeedPostModel.fromJson(
          {...post(), 'editedAt': '2026-11-10T02:00:00Z'}, currentUserID: 'me', author: author);
      expect(edited.isEdited, isTrue);
      expect(edited.copyWith(likeCount: 5).isEdited, isTrue); // kept by copyWith

      final draft = FeedPostModel.fromJson(post(status: 'draft'), currentUserID: 'me', author: author);
      expect(draft.isDraft, isTrue);
      expect(draft.isInteractive, isFalse); // no likes / comments / saves on a draft
      expect(draft.copyWith(content: 'x').isDraft, isTrue);
      expect(draft.isRemoved, isFalse);
      expect(draft.copyWith(content: 'x').isEdited, isFalse);
      expect(FeedPostModel.fromJson(post(status: 'deleted'), currentUserID: 'me', author: author).isInteractive, isFalse);
    });
    test('CP-06 comments: Edited label and replies whose parent is gone', () {
      Map<String, dynamic> row({String? updated, String? parent}) => {
            'commentID': 'c1',
            'postID': 'p1',
            'parentCommentID': parent,
            'authorID': 'u1',
            'content': '@Mei thanks',
            'createdAt': '2026-11-16T01:00:00Z',
            'editedAt': updated,
          };
      final plain = PostCommentModel.fromJson(row(), author: author);
      expect(plain.isEdited, isFalse);
      expect(plain.isOwnedBy('u1'), isTrue);

      final edited = PostCommentModel.fromJson(row(updated: '2026-11-16T02:00:00Z'), author: author);
      expect(edited.isEdited, isTrue);
      expect(edited.copyWith(content: 'new').isEdited, isTrue); // kept by copyWith
      expect(plain.copyWith(content: 'new', editedAt: DateTime.now()).isEdited, isTrue);

      final reply = PostCommentModel.fromJson(row(parent: 'c0'), author: author);
      expect(reply.isReply, isTrue);
      final orphan = reply.copyWith(asTopLevel: true);
      expect(orphan.isReply, isFalse);
      expect(orphan.content, reply.content);
      expect(orphan.commentID, 'c1');
    });
    test('CP-04 time and count labels', () {
      final now = DateTime.now();
      expect(CommunityFormatters.relative(now.subtract(const Duration(seconds: 20))), 'Just now');
      expect(CommunityFormatters.relative(now.add(const Duration(minutes: 2))), 'Just now'); // phone clock behind
      expect(CommunityFormatters.relative(now.subtract(const Duration(minutes: 5))), '5m');
      expect(CommunityFormatters.relative(now.subtract(const Duration(hours: 3))), '3h');
      expect(CommunityFormatters.relative(now.subtract(const Duration(days: 2))), '2d');
      expect(CommunityFormatters.relative(now.subtract(const Duration(days: 15))), '2w');
      expect(CommunityFormatters.count(999), '999');
      expect(CommunityFormatters.count(1200), '1.2k');
      expect(CommunityFormatters.count(9999), '10k');
      expect(CommunityFormatters.count(15000), '15k');
    });
  });

  group('CR - chat', () {
    test('CR-01 chat list preview text', () {
      ChatRoomModel room(MessageModel? m) => ChatRoomModel(roomID: 'r1', otherUser: author, lastMessage: m);
      expect(room(null).previewText('me'), 'Started a chat');
      expect(room(message()).previewText('me'), 'You: Hello');
      expect(room(message(sender: 'u1')).previewText('me'), 'Hello');
      expect(room(message(type: 'image')).previewText('me'), 'You: 📷 Photo');
      expect(room(message(type: 'audio', sender: 'u1')).previewText('me'), '🎤 Voice message');
      expect(room(message(deleted: true)).previewText('me'), 'You: Message deleted');
      expect(room(message(type: 'call_log', content: 'Missed call\n0:00')).previewText('me'), '📞 Missed call · 0:00');
    });
    test('CR-02 participant labels', () {
      expect(author.initial, 'M');
      expect(author.roleLabel, 'Job Seeker');
      expect(const ChatParticipant(userID: 'x', displayName: ' ', role: 'other').initial, 'U');
      expect(const ChatParticipant(userID: 'x', displayName: 'A', role: 'other').roleLabel, 'Member');
    });
    test('CR-03 time labels', () {
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
      expect(ChatFormatters.listTime(null), '');
      expect(ChatFormatters.listTime(yesterday), 'Yesterday');
      expect(ChatFormatters.daySeparator(now), 'Today');
      expect(ChatFormatters.daySeparator(yesterday), 'Yesterday');
      expect(ChatFormatters.isSameDay(DateTime(2026, 1, 1, 0, 1), DateTime(2026, 1, 1, 23, 59)), isTrue);
      expect(ChatFormatters.duration(const Duration(seconds: 67)), '1:07');
    });
    test('CR-04 message read from the database', () {
      final m = MessageModel.fromJson({
        'messageID': 'm1', 'roomID': 'r1', 'senderID': 'u1', 'content': 'Hi',
        'sentAt': '2026-11-09T01:00:00Z', 'isRead': null, 'mediaType': null,
      });
      expect(m.isRead, isFalse);
      expect(m.mediaType, 'text');
      expect(m.isDeleted, isFalse);
      // A row with no text (e.g. edited in the dashboard) must not break the chat
      final empty = MessageModel.fromJson({
        'messageID': 'm2', 'roomID': 'r1', 'senderID': 'u1', 'content': null,
        'sentAt': '2026-11-09T01:00:00Z',
      });
      expect(empty.content, '');
    });
    test('CR-05 editing a sent message (own text message, within 2 minutes)', () {
      final sent = DateTime.utc(2026, 11, 16, 8, 0, 0);
      MessageModel at({String sender = 'me', String type = 'text', bool deleted = false, String? edited}) =>
          MessageModel.fromJson({
            'messageID': 'm1', 'roomID': 'r1', 'senderID': sender, 'content': 'Helo',
            'sentAt': sent.toIso8601String(), 'mediaType': type, 'isDeleted': deleted, 'editedAt': edited,
          });
      final mine = at();
      expect(mine.canBeEditedBy('me', now: sent.add(const Duration(minutes: 1))), isTrue);
      expect(mine.canBeEditedBy('me', now: sent.add(const Duration(minutes: 2))), isFalse); // window over
      expect(mine.canBeEditedBy('someone else', now: sent), isFalse);
      expect(at(type: 'image').canBeEditedBy('me', now: sent), isFalse);
      expect(at(type: 'audio').canBeEditedBy('me', now: sent), isFalse);
      expect(at(deleted: true).canBeEditedBy('me', now: sent), isFalse);

      expect(mine.isEdited, isFalse);
      final edited = at(edited: '2026-11-16T08:01:00Z');
      expect(edited.isEdited, isTrue);
      expect(at(deleted: true, edited: '2026-11-16T08:01:00Z').isEdited, isFalse); // deleted wins

      final changed = mine.copyWith(content: 'Hello', editedAt: DateTime.now());
      expect(changed.content, 'Hello');
      expect(changed.messageID, 'm1');
      expect(changed.isEdited, isTrue);
      // the app never sends the edit time itself (the database sets it)
      expect(changed.toJson().containsKey('editedAt'), isFalse);
    });
  });

  group('SF - private files', () {
    const resume = 'https://abc.supabase.co/storage/v1/object/public/resumes/u1/My%20CV.pdf?x=1';
    test('SF-01 resumes, answer files and chat files are private; others are not', () {
      expect(StorageUrlHelper.isPrivate(resume), isTrue);
      expect(StorageUrlHelper.isPrivate('https://abc.supabase.co/storage/v1/object/public/chat_attachments/chats/r1/a.jpg'), isTrue);
      expect(StorageUrlHelper.isPrivate('https://abc.supabase.co/storage/v1/object/public/community/p.png'), isFalse);
      expect(StorageUrlHelper.isPrivate('https://example.com/a.pdf'), isFalse);
    });
    test('SF-02 bucket and path are read from the stored link', () {
      final p = StorageUrlHelper.parse(resume)!;
      expect(p.bucket, 'resumes');
      expect(p.path, 'u1/My CV.pdf');
      expect(StorageUrlHelper.cacheKey(resume), 'resumes/u1/My CV.pdf');
      expect(StorageUrlHelper.cacheKey('https://example.com/a.pdf'), 'https://example.com/a.pdf');
    });
    test('SF-03 only a file in your own resume folder can be picked for deletion', () {
      const base = 'https://abc.supabase.co/storage/v1/object/public';
      String? owned(String url) => StorageUrlHelper.ownedPath(url, bucket: 'resumes', userId: 'u1');
      expect(owned('$base/resumes/u1/1700000000_old.pdf'), 'u1/1700000000_old.pdf');
      expect(owned('$base/resumes/u2/cv.pdf'), isNull); // someone else's folder
      expect(owned('$base/answer_files/u1/cv.pdf'), isNull); // another bucket
      expect(owned('$base/resumes/u1/../u2/cv.pdf'), isNull);
      expect(owned('https://example.com/u1/cv.pdf'), isNull); // not a storage link
      expect(StorageUrlHelper.ownedPath(null, bucket: 'resumes', userId: 'u1'), isNull);
    });
  });
}
