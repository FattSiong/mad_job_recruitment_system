// Admin > Community: reports and moderation items.
// Run: flutter test test/admin_moderation_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/chat_room_model.dart';
import 'package:mad_job_recruitment_system/models/feed_post_model.dart';
import 'package:mad_job_recruitment_system/models/moderation_item_model.dart';
import 'package:mad_job_recruitment_system/models/post_topic.dart';

const author = ChatParticipant(userID: 'u1', displayName: 'Mei Lin', role: 'job_seeker');

ContentReport report(String reporter, String category, {String? details, String at = '2026-11-17T01:00:00Z'}) =>
    ContentReport.fromJson({
      'reportID': 'r-$reporter-$category',
      'reporterID': reporter,
      'reportCategory': category,
      'additionalDetails': details,
      'reportedAt': at,
    }, idColumn: 'reportID');

Map<String, dynamic> postRow({String status = 'active', String? media}) => {
      'postID': 'p1',
      'authorID': 'u1',
      'content': 'Buy followers here',
      'mediaURL': media,
      'status': status,
      'topic': 'showcase',
      'createdAt': '2026-11-16T03:00:00Z',
    };

void main() {
  group('AM - admin moderation', () {
    test('AM-01 report: blank reason is "Other", blank details are left out', () {
      final r = ContentReport.fromJson({
        'reportID': 'rc1',
        'reporterID': 'u2',
        'reportCategory': '  ',
        'additionalDetails': '   ',
        'reportedAt': '2026-11-17T01:00:00Z',
      }, idColumn: 'reportID');
      expect(r.reportID, 'rc1');
      expect(r.category, 'Other');
      expect(r.details, isNull);
      expect(r.reportedAt.isUtc, isFalse); // shown in local time
    });

    test('AM-02 people are counted once; reasons most common first', () {
      final item = ModerationItem.fromPostJson(postRow(), author: author, reports: [
        report('u2', 'Spam'),
        report('u3', 'Harassment', details: 'rude'),
        report('u3', 'Spam'),
        report('u4', 'Spam'),
      ]);
      expect(item.isReported, isTrue);
      expect(item.reporterCount, 3);
      expect(item.categoryCounts.first.key, 'Spam');
      expect(item.categoryCounts.first.value, 3);
      expect(item.categoryCounts.last.key, 'Harassment');
    });

    test('AM-03 post row: topic, attachment, deleted by author', () {
      final item = ModerationItem.fromPostJson(
        postRow(status: 'author_deleted', media: 'https://x.supabase.co/storage/v1/object/public/post_media/u1/1730000000000_photo.png'),
        author: author,
      );
      expect(item.isPost, isTrue);
      expect(item.topic, PostTopic.showcase);
      expect(item.deletedByAuthor, isTrue);
      expect(item.hasMedia, isTrue);
      expect(item.isReported, isFalse);
      final feed = item.toFeedPost();
      expect(feed.isImage, isTrue);
      expect(feed.mediaFileName, 'photo.png');
    });

    test('AM-04 comment row: reply and the post it is on', () {
      final item = ModerationItem.fromCommentJson({
        'commentID': 'c2',
        'postID': 'p1',
        'parentCommentID': 'c1',
        'authorID': 'u1',
        'content': 'you are wrong',
        'createdAt': '2026-11-16T04:00:00Z',
        'status': 'active',
        'CommunityPost': {'content': 'Interview tips', 'status': 'active'},
      }, author: author);
      expect(item.isPost, isFalse);
      expect(item.isReply, isTrue);
      expect(item.postID, 'p1');
      expect(item.authorID, 'u1');
      expect(item.postContent, 'Interview tips');
      expect(item.hasMedia, isFalse);

      final top = ModerationItem.fromCommentJson({
        'commentID': 'c1', 'postID': 'p1', 'parentCommentID': '', 'authorID': 'u1',
        'content': 'hi', 'createdAt': '2026-11-16T04:00:00Z', 'status': 'active',
      }, author: author);
      expect(top.isReply, isFalse);
      expect(top.postContent, isNull);
    });

    test('AM-05 after dismissing, the item has no reports left', () {
      final item = ModerationItem.fromPostJson(postRow(), author: author, reports: [report('u2', 'Spam')]);
      final cleared = item.withoutReports();
      expect(cleared.isReported, isFalse);
      expect(cleared.id, item.id);
      expect(cleared.content, item.content);
    });

    test('AM-07 already removed content (only its leftover reports to close)', () {
      final removed = ModerationItem.fromPostJson(postRow(status: 'deleted'), author: author,
          reports: [report('u2', 'Spam')]);
      expect(removed.isRemoved, isTrue);
      expect(removed.deletedByAuthor, isFalse);
      expect(removed.isReported, isTrue);
      expect(ModerationItem.fromPostJson(postRow(), author: author).isRemoved, isFalse);
    });

    ModerationItem reportedPost(String id, String content, List<ContentReport> reports) =>
        ModerationItem.fromPostJson({...postRow(), 'postID': id, 'content': content}, author: author, reports: reports);

    test('AM-08 search: text, author, reason, details and reporter name', () {
      final reporter = ContentReport.fromJson({
        'reportID': 'r9', 'reporterID': 'u9', 'reportCategory': 'False Information',
        'additionalDetails': 'fake salary', 'reportedAt': '2026-11-17T01:00:00Z',
      }, idColumn: 'reportID', reporter: const ChatParticipant(userID: 'u9', displayName: 'Ahmad Zaki', role: 'job_seeker'));
      final item = reportedPost('p9', 'Hiring now!', [reporter]);
      for (final q in ['hiring', 'MEI LIN', 'false info', 'salary', 'zaki']) {
        expect(ModerationItem.searchAndSortReported([item], q, ModerationSort.newest), [item], reason: q);
      }
      expect(ModerationItem.searchAndSortReported([item], 'spam', ModerationSort.newest), isEmpty);
      expect(ModerationItem.searchAndSortReported([item], '   ', ModerationSort.newest), [item]);
    });

    test('AM-09 sort: newest report, waiting longest, most reported', () {
      final a = reportedPost('a', 'A', [report('u2', 'Spam', at: '2026-11-17T05:00:00Z')]);
      final b = reportedPost('b', 'B', [
        report('u2', 'Spam', at: '2026-11-17T03:00:00Z'),
        report('u3', 'Spam', at: '2026-11-16T01:00:00Z'),
      ]);
      final c = reportedPost('c', 'C', [report('u4', 'Spam', at: '2026-11-16T09:00:00Z')]);
      List<String> order(ModerationSort s) =>
          ModerationItem.searchAndSortReported([a, b, c], '', s).map((i) => i.id).toList();
      expect(order(ModerationSort.newest), ['a', 'b', 'c']);
      expect(order(ModerationSort.oldest), ['b', 'c', 'a']); // b has waited since 16 Nov 01:00
      expect(order(ModerationSort.mostReported), ['b', 'a', 'c']); // 2 people, then newest
    });

    test('AM-06 feed does not count comments hidden by an admin or deleted while reported', () {
      final post = FeedPostModel.fromJson({
        ...postRow(),
        'PostLike': <dynamic>[],
        'SavedPost': <dynamic>[],
        'PostComment': [
          {'status': 'active'},
          {'status': 'deleted'},
          {'status': 'author_deleted'},
        ],
      }, currentUserID: 'me', author: author);
      expect(post.commentCount, 1);
    });
  });
}
