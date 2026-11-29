//
//  Generated code. Do not modify.
//  source: posts.proto
//
// @dart = 2.12

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_final_fields
// ignore_for_file: unnecessary_import, unnecessary_this, unused_import

import 'dart:core' as $core;

import 'package:fixnum/fixnum.dart' as $fixnum;
import 'package:protobuf/protobuf.dart' as $pb;

import 'google/protobuf/timestamp.pb.dart' as $14;
import 'media.pb.dart' as $5;
import 'posts.pbenum.dart';
import 'sync.pb.dart' as $10;
import 'visibility_moderation.pbenum.dart' as $15;

export 'posts.pbenum.dart';

///  Valid GetPostsRequest formats:
///
///  - `{[listing_type: AllAccessiblePosts]}`
///      - Get ServerPublic/GlobalPublic posts you can see based on your authorization (or lack thereof).
///  - `{listing_type:MyGroupsPosts|FollowingPosts}`
///      - Get posts from groups you're a member of or from users you're following. Authorization required.
///  - `{post_id:}`
///      - Get one post ,including preview data/
///  - `{post_id:, reply_depth: 1}`
///      - Get replies to a post - only support for replyDepth=1 is done for now though.
///  - `{listing_type: MyGroupsPosts|[`GroupPost`](#rellm-GroupPost)sPendingModeration, group_id:}`
///      - Get posts/posts needing moderation for a group. Authorization may be required depending on group visibility.
///  - `{author_user_id:, group_id:}`
///      - Get posts by a user for a group. (TODO)
///  - `{listing_type: AuthorPosts, author_user_id:}`
///      - Get posts by a user. (TODO)
///  - `{listing_type: TextSearch, search_text:}`
///      - Full-text search across accessible posts' author username/real name, title, link, and content.
///      - `{listing_type: TextSearch, search_text:, author_user_id:}` scopes the search to one author.
class GetPostsRequest extends $pb.GeneratedMessage {
  factory GetPostsRequest({
    $core.String? postId,
    $core.String? authorUserId,
    $core.String? groupId,
    $core.int? replyDepth,
    PostContext? context,
    $core.String? searchText,
    $14.Timestamp? publishedOrCreatedBefore,
    $core.String? postIds,
    PostListingType? listingType,
    $core.int? page,
    $core.Iterable<$core.String>? excludedAuthorUserIds,
  }) {
    final $result = create();
    if (postId != null) {
      $result.postId = postId;
    }
    if (authorUserId != null) {
      $result.authorUserId = authorUserId;
    }
    if (groupId != null) {
      $result.groupId = groupId;
    }
    if (replyDepth != null) {
      $result.replyDepth = replyDepth;
    }
    if (context != null) {
      $result.context = context;
    }
    if (searchText != null) {
      $result.searchText = searchText;
    }
    if (publishedOrCreatedBefore != null) {
      $result.publishedOrCreatedBefore = publishedOrCreatedBefore;
    }
    if (postIds != null) {
      $result.postIds = postIds;
    }
    if (listingType != null) {
      $result.listingType = listingType;
    }
    if (page != null) {
      $result.page = page;
    }
    if (excludedAuthorUserIds != null) {
      $result.excludedAuthorUserIds.addAll(excludedAuthorUserIds);
    }
    return $result;
  }
  GetPostsRequest._() : super();
  factory GetPostsRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetPostsRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetPostsRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'postId')
    ..aOS(2, _omitFieldNames ? '' : 'authorUserId')
    ..aOS(3, _omitFieldNames ? '' : 'groupId')
    ..a<$core.int>(4, _omitFieldNames ? '' : 'replyDepth', $pb.PbFieldType.OU3)
    ..e<PostContext>(5, _omitFieldNames ? '' : 'context', $pb.PbFieldType.OE, defaultOrMaker: PostContext.POST, valueOf: PostContext.valueOf, enumValues: PostContext.values)
    ..aOS(7, _omitFieldNames ? '' : 'searchText')
    ..aOM<$14.Timestamp>(8, _omitFieldNames ? '' : 'publishedOrCreatedBefore', subBuilder: $14.Timestamp.create)
    ..aOS(9, _omitFieldNames ? '' : 'postIds')
    ..e<PostListingType>(10, _omitFieldNames ? '' : 'listingType', $pb.PbFieldType.OE, defaultOrMaker: PostListingType.ALL_ACCESSIBLE_POSTS, valueOf: PostListingType.valueOf, enumValues: PostListingType.values)
    ..a<$core.int>(15, _omitFieldNames ? '' : 'page', $pb.PbFieldType.OU3)
    ..pPS(16, _omitFieldNames ? '' : 'excludedAuthorUserIds')
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetPostsRequest clone() => GetPostsRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetPostsRequest copyWith(void Function(GetPostsRequest) updates) => super.copyWith((message) => updates(message as GetPostsRequest)) as GetPostsRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetPostsRequest create() => GetPostsRequest._();
  GetPostsRequest createEmptyInstance() => create();
  static $pb.PbList<GetPostsRequest> createRepeated() => $pb.PbList<GetPostsRequest>();
  @$core.pragma('dart2js:noInline')
  static GetPostsRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetPostsRequest>(create);
  static GetPostsRequest? _defaultInstance;

  /// Returns the single post with the given ID.
  @$pb.TagNumber(1)
  $core.String get postId => $_getSZ(0);
  @$pb.TagNumber(1)
  set postId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasPostId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPostId() => clearField(1);

  /// Limits results to those by the given author user ID.
  @$pb.TagNumber(2)
  $core.String get authorUserId => $_getSZ(1);
  @$pb.TagNumber(2)
  set authorUserId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasAuthorUserId() => $_has(1);
  @$pb.TagNumber(2)
  void clearAuthorUserId() => clearField(2);

  /// Limits results to those in the given group ID.
  @$pb.TagNumber(3)
  $core.String get groupId => $_getSZ(2);
  @$pb.TagNumber(3)
  set groupId($core.String v) { $_setString(2, v); }
  @$pb.TagNumber(3)
  $core.bool hasGroupId() => $_has(2);
  @$pb.TagNumber(3)
  void clearGroupId() => clearField(3);

  /// Only supported for depth=2 for now.
  @$pb.TagNumber(4)
  $core.int get replyDepth => $_getIZ(3);
  @$pb.TagNumber(4)
  set replyDepth($core.int v) { $_setUnsignedInt32(3, v); }
  @$pb.TagNumber(4)
  $core.bool hasReplyDepth() => $_has(3);
  @$pb.TagNumber(4)
  void clearReplyDepth() => clearField(4);

  /// Only POST and REPLY are supported for now.
  @$pb.TagNumber(5)
  PostContext get context => $_getN(4);
  @$pb.TagNumber(5)
  set context(PostContext v) { setField(5, v); }
  @$pb.TagNumber(5)
  $core.bool hasContext() => $_has(4);
  @$pb.TagNumber(5)
  void clearContext() => clearField(5);

  /// Full-text search query, matched against the author's username/real name and the post's
  /// title/link/content. Required (and only used) when `listing_type` is `TEXT_SEARCH`.
  @$pb.TagNumber(7)
  $core.String get searchText => $_getSZ(5);
  @$pb.TagNumber(7)
  set searchText($core.String v) { $_setString(5, v); }
  @$pb.TagNumber(7)
  $core.bool hasSearchText() => $_has(5);
  @$pb.TagNumber(7)
  void clearSearchText() => clearField(7);

  /// Request to only return posts that were published or created before the given timestamp.
  @$pb.TagNumber(8)
  $14.Timestamp get publishedOrCreatedBefore => $_getN(6);
  @$pb.TagNumber(8)
  set publishedOrCreatedBefore($14.Timestamp v) { setField(8, v); }
  @$pb.TagNumber(8)
  $core.bool hasPublishedOrCreatedBefore() => $_has(6);
  @$pb.TagNumber(8)
  void clearPublishedOrCreatedBefore() => clearField(8);
  @$pb.TagNumber(8)
  $14.Timestamp ensurePublishedOrCreatedBefore() => $_ensure(6);

  /// Returns expanded posts with the given IDs.
  @$pb.TagNumber(9)
  $core.String get postIds => $_getSZ(7);
  @$pb.TagNumber(9)
  set postIds($core.String v) { $_setString(7, v); }
  @$pb.TagNumber(9)
  $core.bool hasPostIds() => $_has(7);
  @$pb.TagNumber(9)
  void clearPostIds() => clearField(9);

  /// The listing type of the request. See [`PostListingType`](#rellm-PostListingType) for more info.
  @$pb.TagNumber(10)
  PostListingType get listingType => $_getN(8);
  @$pb.TagNumber(10)
  set listingType(PostListingType v) { setField(10, v); }
  @$pb.TagNumber(10)
  $core.bool hasListingType() => $_has(8);
  @$pb.TagNumber(10)
  void clearListingType() => clearField(10);

  /// The page of results to return. Defaults to 0.
  @$pb.TagNumber(15)
  $core.int get page => $_getIZ(9);
  @$pb.TagNumber(15)
  set page($core.int v) { $_setUnsignedInt32(9, v); }
  @$pb.TagNumber(15)
  $core.bool hasPage() => $_has(9);
  @$pb.TagNumber(15)
  void clearPage() => clearField(15);

  /// Excludes results by any of the given author user IDs. Applies to every feed-style listing (all
  /// listing types except single `post_id`/reply lookups). Numbered out of order (it logically belongs
  /// right after `author_user_id`) so as not to break compatibility; the order will be straightened out in a
  /// later protocol version.
  @$pb.TagNumber(16)
  $core.List<$core.String> get excludedAuthorUserIds => $_getList(10);
}

/// Used for getting posts.
class GetPostsResponse extends $pb.GeneratedMessage {
  factory GetPostsResponse({
    $core.Iterable<Post>? posts,
  }) {
    final $result = create();
    if (posts != null) {
      $result.posts.addAll(posts);
    }
    return $result;
  }
  GetPostsResponse._() : super();
  factory GetPostsResponse.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetPostsResponse.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetPostsResponse', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..pc<Post>(1, _omitFieldNames ? '' : 'posts', $pb.PbFieldType.PM, subBuilder: Post.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetPostsResponse clone() => GetPostsResponse()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetPostsResponse copyWith(void Function(GetPostsResponse) updates) => super.copyWith((message) => updates(message as GetPostsResponse)) as GetPostsResponse;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetPostsResponse create() => GetPostsResponse._();
  GetPostsResponse createEmptyInstance() => create();
  static $pb.PbList<GetPostsResponse> createRepeated() => $pb.PbList<GetPostsResponse>();
  @$core.pragma('dart2js:noInline')
  static GetPostsResponse getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetPostsResponse>(create);
  static GetPostsResponse? _defaultInstance;

  /// The posts returned by the request.
  @$pb.TagNumber(1)
  $core.List<Post> get posts => $_getList(0);
}

///  A `Post` is a message that can be posted to the server. Its `visibility`
///  as well as any associated [`GroupPost`](#rellm-GroupPost)s and [`UserPost`](#rellm-UserPost)s determine what users
///  see it and where.
///
///  `Post`s are also a fundamental unit of the system. They provide a building block
///  of Visibility and Moderation management that is used throughout Posts, Replies, Events,
///  and Occasions.
class Post extends $pb.GeneratedMessage {
  factory Post({
    $core.String? id,
    $5.Author? author,
    $core.String? replyToPostId,
    $core.String? title,
    $core.String? link,
    $core.String? content,
    $core.int? responseCount,
    $core.int? replyCount,
    $core.int? groupCount,
    $core.Iterable<$5.MediaReference>? media,
    $core.bool? mediaGenerated,
    $core.bool? shareable,
    PostContext? context,
    $15.Visibility? visibility,
    $15.Moderation? moderation,
    PostMediaLayout? postMediaLayout,
    GroupPost? currentGroupPost,
    $core.Iterable<Post>? replies,
    $14.Timestamp? createdAt,
    $14.Timestamp? updatedAt,
    $14.Timestamp? publishedAt,
    $14.Timestamp? lastActivityAt,
    $fixnum.Int64? unauthenticatedStarCount,
    $core.Iterable<$10.SyncDestinationStatus>? syncDestinations,
    $10.SyncSource? syncSource,
    Post? quotedPost,
    $core.Iterable<Tag>? tags,
  }) {
    final $result = create();
    if (id != null) {
      $result.id = id;
    }
    if (author != null) {
      $result.author = author;
    }
    if (replyToPostId != null) {
      $result.replyToPostId = replyToPostId;
    }
    if (title != null) {
      $result.title = title;
    }
    if (link != null) {
      $result.link = link;
    }
    if (content != null) {
      $result.content = content;
    }
    if (responseCount != null) {
      $result.responseCount = responseCount;
    }
    if (replyCount != null) {
      $result.replyCount = replyCount;
    }
    if (groupCount != null) {
      $result.groupCount = groupCount;
    }
    if (media != null) {
      $result.media.addAll(media);
    }
    if (mediaGenerated != null) {
      $result.mediaGenerated = mediaGenerated;
    }
    if (shareable != null) {
      $result.shareable = shareable;
    }
    if (context != null) {
      $result.context = context;
    }
    if (visibility != null) {
      $result.visibility = visibility;
    }
    if (moderation != null) {
      $result.moderation = moderation;
    }
    if (postMediaLayout != null) {
      $result.postMediaLayout = postMediaLayout;
    }
    if (currentGroupPost != null) {
      $result.currentGroupPost = currentGroupPost;
    }
    if (replies != null) {
      $result.replies.addAll(replies);
    }
    if (createdAt != null) {
      $result.createdAt = createdAt;
    }
    if (updatedAt != null) {
      $result.updatedAt = updatedAt;
    }
    if (publishedAt != null) {
      $result.publishedAt = publishedAt;
    }
    if (lastActivityAt != null) {
      $result.lastActivityAt = lastActivityAt;
    }
    if (unauthenticatedStarCount != null) {
      $result.unauthenticatedStarCount = unauthenticatedStarCount;
    }
    if (syncDestinations != null) {
      $result.syncDestinations.addAll(syncDestinations);
    }
    if (syncSource != null) {
      $result.syncSource = syncSource;
    }
    if (quotedPost != null) {
      $result.quotedPost = quotedPost;
    }
    if (tags != null) {
      $result.tags.addAll(tags);
    }
    return $result;
  }
  Post._() : super();
  factory Post.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory Post.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'Post', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'id')
    ..aOM<$5.Author>(2, _omitFieldNames ? '' : 'author', subBuilder: $5.Author.create)
    ..aOS(3, _omitFieldNames ? '' : 'replyToPostId')
    ..aOS(4, _omitFieldNames ? '' : 'title')
    ..aOS(5, _omitFieldNames ? '' : 'link')
    ..aOS(6, _omitFieldNames ? '' : 'content')
    ..a<$core.int>(7, _omitFieldNames ? '' : 'responseCount', $pb.PbFieldType.O3)
    ..a<$core.int>(8, _omitFieldNames ? '' : 'replyCount', $pb.PbFieldType.O3)
    ..a<$core.int>(9, _omitFieldNames ? '' : 'groupCount', $pb.PbFieldType.O3)
    ..pc<$5.MediaReference>(10, _omitFieldNames ? '' : 'media', $pb.PbFieldType.PM, subBuilder: $5.MediaReference.create)
    ..aOB(11, _omitFieldNames ? '' : 'mediaGenerated')
    ..aOB(13, _omitFieldNames ? '' : 'shareable')
    ..e<PostContext>(14, _omitFieldNames ? '' : 'context', $pb.PbFieldType.OE, defaultOrMaker: PostContext.POST, valueOf: PostContext.valueOf, enumValues: PostContext.values)
    ..e<$15.Visibility>(15, _omitFieldNames ? '' : 'visibility', $pb.PbFieldType.OE, defaultOrMaker: $15.Visibility.VISIBILITY_UNKNOWN, valueOf: $15.Visibility.valueOf, enumValues: $15.Visibility.values)
    ..e<$15.Moderation>(16, _omitFieldNames ? '' : 'moderation', $pb.PbFieldType.OE, defaultOrMaker: $15.Moderation.MODERATION_UNKNOWN, valueOf: $15.Moderation.valueOf, enumValues: $15.Moderation.values)
    ..e<PostMediaLayout>(17, _omitFieldNames ? '' : 'postMediaLayout', $pb.PbFieldType.OE, defaultOrMaker: PostMediaLayout.MEDIA_LAYOUT_STANDARD, valueOf: PostMediaLayout.valueOf, enumValues: PostMediaLayout.values)
    ..aOM<GroupPost>(18, _omitFieldNames ? '' : 'currentGroupPost', subBuilder: GroupPost.create)
    ..pc<Post>(19, _omitFieldNames ? '' : 'replies', $pb.PbFieldType.PM, subBuilder: Post.create)
    ..aOM<$14.Timestamp>(20, _omitFieldNames ? '' : 'createdAt', subBuilder: $14.Timestamp.create)
    ..aOM<$14.Timestamp>(21, _omitFieldNames ? '' : 'updatedAt', subBuilder: $14.Timestamp.create)
    ..aOM<$14.Timestamp>(22, _omitFieldNames ? '' : 'publishedAt', subBuilder: $14.Timestamp.create)
    ..aOM<$14.Timestamp>(23, _omitFieldNames ? '' : 'lastActivityAt', subBuilder: $14.Timestamp.create)
    ..aInt64(24, _omitFieldNames ? '' : 'unauthenticatedStarCount')
    ..pc<$10.SyncDestinationStatus>(25, _omitFieldNames ? '' : 'syncDestinations', $pb.PbFieldType.PM, subBuilder: $10.SyncDestinationStatus.create)
    ..aOM<$10.SyncSource>(26, _omitFieldNames ? '' : 'syncSource', subBuilder: $10.SyncSource.create)
    ..aOM<Post>(27, _omitFieldNames ? '' : 'quotedPost', subBuilder: Post.create)
    ..pc<Tag>(28, _omitFieldNames ? '' : 'tags', $pb.PbFieldType.PM, subBuilder: Tag.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  Post clone() => Post()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  Post copyWith(void Function(Post) updates) => super.copyWith((message) => updates(message as Post)) as Post;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static Post create() => Post._();
  Post createEmptyInstance() => create();
  static $pb.PbList<Post> createRepeated() => $pb.PbList<Post>();
  @$core.pragma('dart2js:noInline')
  static Post getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<Post>(create);
  static Post? _defaultInstance;

  /// Unique ID of the post.
  @$pb.TagNumber(1)
  $core.String get id => $_getSZ(0);
  @$pb.TagNumber(1)
  set id($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasId() => $_has(0);
  @$pb.TagNumber(1)
  void clearId() => clearField(1);

  /// The author of the post. This is a smaller version of User.
  @$pb.TagNumber(2)
  $5.Author get author => $_getN(1);
  @$pb.TagNumber(2)
  set author($5.Author v) { setField(2, v); }
  @$pb.TagNumber(2)
  $core.bool hasAuthor() => $_has(1);
  @$pb.TagNumber(2)
  void clearAuthor() => clearField(2);
  @$pb.TagNumber(2)
  $5.Author ensureAuthor() => $_ensure(1);

  /// If this is a reply, this is the ID of the post it's replying to.
  @$pb.TagNumber(3)
  $core.String get replyToPostId => $_getSZ(2);
  @$pb.TagNumber(3)
  set replyToPostId($core.String v) { $_setString(2, v); }
  @$pb.TagNumber(3)
  $core.bool hasReplyToPostId() => $_has(2);
  @$pb.TagNumber(3)
  void clearReplyToPostId() => clearField(3);

  /// The title of the post. This is invalid for replies.
  @$pb.TagNumber(4)
  $core.String get title => $_getSZ(3);
  @$pb.TagNumber(4)
  set title($core.String v) { $_setString(3, v); }
  @$pb.TagNumber(4)
  $core.bool hasTitle() => $_has(3);
  @$pb.TagNumber(4)
  void clearTitle() => clearField(4);

  /// The link of the post. This is invalid for replies.
  @$pb.TagNumber(5)
  $core.String get link => $_getSZ(4);
  @$pb.TagNumber(5)
  set link($core.String v) { $_setString(4, v); }
  @$pb.TagNumber(5)
  $core.bool hasLink() => $_has(4);
  @$pb.TagNumber(5)
  void clearLink() => clearField(5);

  /// The content of the post. This is required for replies.
  @$pb.TagNumber(6)
  $core.String get content => $_getSZ(5);
  @$pb.TagNumber(6)
  set content($core.String v) { $_setString(5, v); }
  @$pb.TagNumber(6)
  $core.bool hasContent() => $_has(5);
  @$pb.TagNumber(6)
  void clearContent() => clearField(6);

  /// The number of responses (replies *and* replies to replies, etc.) to this post.
  @$pb.TagNumber(7)
  $core.int get responseCount => $_getIZ(6);
  @$pb.TagNumber(7)
  set responseCount($core.int v) { $_setSignedInt32(6, v); }
  @$pb.TagNumber(7)
  $core.bool hasResponseCount() => $_has(6);
  @$pb.TagNumber(7)
  void clearResponseCount() => clearField(7);

  /// The number of *direct* replies to this post.
  @$pb.TagNumber(8)
  $core.int get replyCount => $_getIZ(7);
  @$pb.TagNumber(8)
  set replyCount($core.int v) { $_setSignedInt32(7, v); }
  @$pb.TagNumber(8)
  $core.bool hasReplyCount() => $_has(7);
  @$pb.TagNumber(8)
  void clearReplyCount() => clearField(8);

  /// The number of groups this post is in.
  @$pb.TagNumber(9)
  $core.int get groupCount => $_getIZ(8);
  @$pb.TagNumber(9)
  set groupCount($core.int v) { $_setSignedInt32(8, v); }
  @$pb.TagNumber(9)
  $core.bool hasGroupCount() => $_has(8);
  @$pb.TagNumber(9)
  void clearGroupCount() => clearField(9);

  /// List of Media IDs associated with this post. Order is preserved.
  @$pb.TagNumber(10)
  $core.List<$5.MediaReference> get media => $_getList(9);

  /// Flag indicating whether Media has been generated for this Post.
  /// Currently previews are generated for any Link post.
  @$pb.TagNumber(11)
  $core.bool get mediaGenerated => $_getBF(10);
  @$pb.TagNumber(11)
  set mediaGenerated($core.bool v) { $_setBool(10, v); }
  @$pb.TagNumber(11)
  $core.bool hasMediaGenerated() => $_has(10);
  @$pb.TagNumber(11)
  void clearMediaGenerated() => clearField(11);

  /// Flag indicating a `LIMITED` or `SERVER_PUBLIC` post can be shared with groups and individuals,
  /// and a `DIRECT` post can be shared with individuals.
  @$pb.TagNumber(13)
  $core.bool get shareable => $_getBF(11);
  @$pb.TagNumber(13)
  set shareable($core.bool v) { $_setBool(11, v); }
  @$pb.TagNumber(13)
  $core.bool hasShareable() => $_has(11);
  @$pb.TagNumber(13)
  void clearShareable() => clearField(13);

  /// Context of the Post (`POST`, `REPLY`, `EVENT`, or `OCCASION`.)
  @$pb.TagNumber(14)
  PostContext get context => $_getN(12);
  @$pb.TagNumber(14)
  set context(PostContext v) { setField(14, v); }
  @$pb.TagNumber(14)
  $core.bool hasContext() => $_has(12);
  @$pb.TagNumber(14)
  void clearContext() => clearField(14);

  /// The visibility of the Post.
  @$pb.TagNumber(15)
  $15.Visibility get visibility => $_getN(13);
  @$pb.TagNumber(15)
  set visibility($15.Visibility v) { setField(15, v); }
  @$pb.TagNumber(15)
  $core.bool hasVisibility() => $_has(13);
  @$pb.TagNumber(15)
  void clearVisibility() => clearField(15);

  /// The moderation of the Post.
  @$pb.TagNumber(16)
  $15.Moderation get moderation => $_getN(14);
  @$pb.TagNumber(16)
  set moderation($15.Moderation v) { setField(16, v); }
  @$pb.TagNumber(16)
  $core.bool hasModeration() => $_has(14);
  @$pb.TagNumber(16)
  void clearModeration() => clearField(16);

  /// The desired end-user layout of Media attached to the post.
  @$pb.TagNumber(17)
  PostMediaLayout get postMediaLayout => $_getN(15);
  @$pb.TagNumber(17)
  set postMediaLayout(PostMediaLayout v) { setField(17, v); }
  @$pb.TagNumber(17)
  $core.bool hasPostMediaLayout() => $_has(15);
  @$pb.TagNumber(17)
  void clearPostMediaLayout() => clearField(17);

  /// If the Post was retrieved from GetPosts with a group_id, the GroupPost
  /// metadata may be returned along with the Post.
  @$pb.TagNumber(18)
  GroupPost get currentGroupPost => $_getN(16);
  @$pb.TagNumber(18)
  set currentGroupPost(GroupPost v) { setField(18, v); }
  @$pb.TagNumber(18)
  $core.bool hasCurrentGroupPost() => $_has(16);
  @$pb.TagNumber(18)
  void clearCurrentGroupPost() => clearField(18);
  @$pb.TagNumber(18)
  GroupPost ensureCurrentGroupPost() => $_ensure(16);

  /// Hierarchical replies to this post. There will never be more than `reply_count` replies. However,
  /// there may be fewer than `reply_count` replies if some replies are
  /// hidden by moderation or visibility. Replies are not generally loaded by default, but can be added to Posts
  /// in the frontend.
  @$pb.TagNumber(19)
  $core.List<Post> get replies => $_getList(17);

  /// The time the post was created.
  @$pb.TagNumber(20)
  $14.Timestamp get createdAt => $_getN(18);
  @$pb.TagNumber(20)
  set createdAt($14.Timestamp v) { setField(20, v); }
  @$pb.TagNumber(20)
  $core.bool hasCreatedAt() => $_has(18);
  @$pb.TagNumber(20)
  void clearCreatedAt() => clearField(20);
  @$pb.TagNumber(20)
  $14.Timestamp ensureCreatedAt() => $_ensure(18);

  /// The time the post was last updated.
  @$pb.TagNumber(21)
  $14.Timestamp get updatedAt => $_getN(19);
  @$pb.TagNumber(21)
  set updatedAt($14.Timestamp v) { setField(21, v); }
  @$pb.TagNumber(21)
  $core.bool hasUpdatedAt() => $_has(19);
  @$pb.TagNumber(21)
  void clearUpdatedAt() => clearField(21);
  @$pb.TagNumber(21)
  $14.Timestamp ensureUpdatedAt() => $_ensure(19);

  /// The time the post was published (its visibility first changed to `SERVER_PUBLIC` or `GLOBAL_PUBLIC`).
  @$pb.TagNumber(22)
  $14.Timestamp get publishedAt => $_getN(20);
  @$pb.TagNumber(22)
  set publishedAt($14.Timestamp v) { setField(22, v); }
  @$pb.TagNumber(22)
  $core.bool hasPublishedAt() => $_has(20);
  @$pb.TagNumber(22)
  void clearPublishedAt() => clearField(22);
  @$pb.TagNumber(22)
  $14.Timestamp ensurePublishedAt() => $_ensure(20);

  /// The time the post was last interacted with (replied to, etc.)
  @$pb.TagNumber(23)
  $14.Timestamp get lastActivityAt => $_getN(21);
  @$pb.TagNumber(23)
  set lastActivityAt($14.Timestamp v) { setField(23, v); }
  @$pb.TagNumber(23)
  $core.bool hasLastActivityAt() => $_has(21);
  @$pb.TagNumber(23)
  void clearLastActivityAt() => clearField(23);
  @$pb.TagNumber(23)
  $14.Timestamp ensureLastActivityAt() => $_ensure(21);

  /// The number of unauthenticated stars on the post.
  @$pb.TagNumber(24)
  $fixnum.Int64 get unauthenticatedStarCount => $_getI64(22);
  @$pb.TagNumber(24)
  set unauthenticatedStarCount($fixnum.Int64 v) { $_setInt64(22, v); }
  @$pb.TagNumber(24)
  $core.bool hasUnauthenticatedStarCount() => $_has(22);
  @$pb.TagNumber(24)
  void clearUnauthenticatedStarCount() => clearField(24);

  /// SyncDestinations this post has been synced (cross-posted) to, and their status.
  @$pb.TagNumber(25)
  $core.List<$10.SyncDestinationStatus> get syncDestinations => $_getList(23);

  /// If the Post was created/is kept in sync from a [`SyncSource`](#rellm-SyncSource) (an ICS
  /// Event/Occasion, or an RSS/Atom feed item), this is the source it was synced from.
  /// Only its media should be considered editable for such a Post.
  @$pb.TagNumber(26)
  $10.SyncSource get syncSource => $_getN(24);
  @$pb.TagNumber(26)
  set syncSource($10.SyncSource v) { setField(26, v); }
  @$pb.TagNumber(26)
  $core.bool hasSyncSource() => $_has(24);
  @$pb.TagNumber(26)
  void clearSyncSource() => clearField(26);
  @$pb.TagNumber(26)
  $10.SyncSource ensureSyncSource() => $_ensure(24);

  ///  A post this post quotes (embeds), for posts translated from a federated network such as Bluesky
  ///  or Mastodon. Only ever set client-side by the Elm frontend's federation translators -- Rellm
  ///  servers never populate it. May itself quote another post, up to however many levels the client
  ///  chose to resolve.
  ///
  ///  A Rellm post quotes another post by putting a link to it in its own `link` -- clients embed it
  ///  when `link` is (or points at) a `/post/{id}`, `/event/{id}` or short `/{x}{id}` URL on any Rellm
  ///  server, or a Bluesky or Mastodon post (its own URL, or a Rellm `/post/{id}@bluesky:` /
  ///  `@mastodon:{host}` route). That's only meaningful on a `POST`-context post (`link` is invalid for replies).
  @$pb.TagNumber(27)
  Post get quotedPost => $_getN(25);
  @$pb.TagNumber(27)
  set quotedPost(Post v) { setField(27, v); }
  @$pb.TagNumber(27)
  $core.bool hasQuotedPost() => $_has(25);
  @$pb.TagNumber(27)
  void clearQuotedPost() => clearField(27);
  @$pb.TagNumber(27)
  Post ensureQuotedPost() => $_ensure(25);

  /// Users tagged in this post (or, for an `EVENT`-context post, in the [`Event`](#rellm-Event)). Only ever set on
  /// `POST`- and `EVENT`-context posts, and only by `GetPosts`/`GetEvents`/`CreatePost`/`CreateEvent`/`UpdatePost`/etc.
  /// responses -- *ignored on requests* except by `CreatePost`/`CreateEvent` (the initial tags, as `Tag.tagged_user`s);
  /// after that tags are managed with [`SetPostTags`](#grpc-api-SetPostTags). Everyone sees `APPROVED` tags; the post's author
  /// (and Admins) also see the `PENDING` ones awaiting approval, and each tagged user also sees their own `PENDING`/`REJECTED`
  /// tag. `REJECTED` tags are never shown to anyone else.
  @$pb.TagNumber(28)
  $core.List<Tag> get tags => $_getList(26);
}

///  A user tagged in a [`Post`](#rellm-Post) or [`Event`](#rellm-Event) (an event is tagged through its own `post`).
///
///  Who may tag whom: only a post's author (or an Admin) tags users, never in replies, and an author can't tag themself
///  (they're already named on the post -- `INVALID_ARGUMENT`, `cannot_tag_self`). A tag is `APPROVED` straight away only
///  when the tagged user is a *friend* (a mutual follow) of the author whose `friend_tag_moderation` is `UNMODERATED`;
///  every other tag is created `PENDING` and only shows to the public once the tagged user approves it with
///  [`UpdateTag`](#grpc-api-UpdateTag). A tagged user can also `REJECT` a tag at any time (even one they approved
///  earlier); a rejected tag stays on record, hidden, so the author can't just re-tag them -- see
///  [`SetPostTagsRequest`](#rellm-SetPostTagsRequest).
class Tag extends $pb.GeneratedMessage {
  factory Tag({
    $core.String? postId,
    $5.Author? taggedUser,
    $5.Author? taggedBy,
    $15.Moderation? moderation,
    $14.Timestamp? createdAt,
    Post? post,
  }) {
    final $result = create();
    if (postId != null) {
      $result.postId = postId;
    }
    if (taggedUser != null) {
      $result.taggedUser = taggedUser;
    }
    if (taggedBy != null) {
      $result.taggedBy = taggedBy;
    }
    if (moderation != null) {
      $result.moderation = moderation;
    }
    if (createdAt != null) {
      $result.createdAt = createdAt;
    }
    if (post != null) {
      $result.post = post;
    }
    return $result;
  }
  Tag._() : super();
  factory Tag.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory Tag.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'Tag', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'postId')
    ..aOM<$5.Author>(2, _omitFieldNames ? '' : 'taggedUser', subBuilder: $5.Author.create)
    ..aOM<$5.Author>(3, _omitFieldNames ? '' : 'taggedBy', subBuilder: $5.Author.create)
    ..e<$15.Moderation>(4, _omitFieldNames ? '' : 'moderation', $pb.PbFieldType.OE, defaultOrMaker: $15.Moderation.MODERATION_UNKNOWN, valueOf: $15.Moderation.valueOf, enumValues: $15.Moderation.values)
    ..aOM<$14.Timestamp>(5, _omitFieldNames ? '' : 'createdAt', subBuilder: $14.Timestamp.create)
    ..aOM<Post>(6, _omitFieldNames ? '' : 'post', subBuilder: Post.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  Tag clone() => Tag()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  Tag copyWith(void Function(Tag) updates) => super.copyWith((message) => updates(message as Tag)) as Tag;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static Tag create() => Tag._();
  Tag createEmptyInstance() => create();
  static $pb.PbList<Tag> createRepeated() => $pb.PbList<Tag>();
  @$core.pragma('dart2js:noInline')
  static Tag getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<Tag>(create);
  static Tag? _defaultInstance;

  /// The ID of the tagged post.
  @$pb.TagNumber(1)
  $core.String get postId => $_getSZ(0);
  @$pb.TagNumber(1)
  set postId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasPostId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPostId() => clearField(1);

  /// The tagged user. Only `user_id` is required when sending a Tag.
  @$pb.TagNumber(2)
  $5.Author get taggedUser => $_getN(1);
  @$pb.TagNumber(2)
  set taggedUser($5.Author v) { setField(2, v); }
  @$pb.TagNumber(2)
  $core.bool hasTaggedUser() => $_has(1);
  @$pb.TagNumber(2)
  void clearTaggedUser() => clearField(2);
  @$pb.TagNumber(2)
  $5.Author ensureTaggedUser() => $_ensure(1);

  /// The user who added the tag (the post's author, unless an Admin tagged on their behalf).
  @$pb.TagNumber(3)
  $5.Author get taggedBy => $_getN(2);
  @$pb.TagNumber(3)
  set taggedBy($5.Author v) { setField(3, v); }
  @$pb.TagNumber(3)
  $core.bool hasTaggedBy() => $_has(2);
  @$pb.TagNumber(3)
  void clearTaggedBy() => clearField(3);
  @$pb.TagNumber(3)
  $5.Author ensureTaggedBy() => $_ensure(2);

  /// `PENDING` (awaiting the tagged user's approval), `APPROVED` or `REJECTED`.
  @$pb.TagNumber(4)
  $15.Moderation get moderation => $_getN(3);
  @$pb.TagNumber(4)
  set moderation($15.Moderation v) { setField(4, v); }
  @$pb.TagNumber(4)
  $core.bool hasModeration() => $_has(3);
  @$pb.TagNumber(4)
  void clearModeration() => clearField(4);

  /// When the tag was added.
  @$pb.TagNumber(5)
  $14.Timestamp get createdAt => $_getN(4);
  @$pb.TagNumber(5)
  set createdAt($14.Timestamp v) { setField(5, v); }
  @$pb.TagNumber(5)
  $core.bool hasCreatedAt() => $_has(4);
  @$pb.TagNumber(5)
  void clearCreatedAt() => clearField(5);
  @$pb.TagNumber(5)
  $14.Timestamp ensureCreatedAt() => $_ensure(4);

  /// The tagged post. Only set on the Tags returned by [`GetTags`](#grpc-api-GetTags), and only when the tagged user
  /// can see the post -- so the tagged user can decide whether to approve the tag.
  @$pb.TagNumber(6)
  Post get post => $_getN(5);
  @$pb.TagNumber(6)
  set post(Post v) { setField(6, v); }
  @$pb.TagNumber(6)
  $core.bool hasPost() => $_has(5);
  @$pb.TagNumber(6)
  void clearPost() => clearField(6);
  @$pb.TagNumber(6)
  Post ensurePost() => $_ensure(5);
}

/// Replaces the set of users tagged in a post. Existing tags keep their moderation (an `APPROVED` tag stays approved,
/// a `REJECTED` one stays rejected and hidden); tags for users no longer listed are removed; newly listed users get
/// a tag whose moderation follows the rules described on [`Tag`](#rellm-Tag).
class SetPostTagsRequest extends $pb.GeneratedMessage {
  factory SetPostTagsRequest({
    $core.String? postId,
    $core.Iterable<$core.String>? taggedUserIds,
  }) {
    final $result = create();
    if (postId != null) {
      $result.postId = postId;
    }
    if (taggedUserIds != null) {
      $result.taggedUserIds.addAll(taggedUserIds);
    }
    return $result;
  }
  SetPostTagsRequest._() : super();
  factory SetPostTagsRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory SetPostTagsRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'SetPostTagsRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'postId')
    ..pPS(2, _omitFieldNames ? '' : 'taggedUserIds')
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  SetPostTagsRequest clone() => SetPostTagsRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  SetPostTagsRequest copyWith(void Function(SetPostTagsRequest) updates) => super.copyWith((message) => updates(message as SetPostTagsRequest)) as SetPostTagsRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static SetPostTagsRequest create() => SetPostTagsRequest._();
  SetPostTagsRequest createEmptyInstance() => create();
  static $pb.PbList<SetPostTagsRequest> createRepeated() => $pb.PbList<SetPostTagsRequest>();
  @$core.pragma('dart2js:noInline')
  static SetPostTagsRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SetPostTagsRequest>(create);
  static SetPostTagsRequest? _defaultInstance;

  /// The post (or event -- an event's ID is its post's ID) to tag users in. Must be a `POST`- or `EVENT`-context post.
  @$pb.TagNumber(1)
  $core.String get postId => $_getSZ(0);
  @$pb.TagNumber(1)
  set postId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasPostId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPostId() => clearField(1);

  /// The complete set of users to be tagged, replacing the current one. At most 25, and never the post's own author.
  @$pb.TagNumber(2)
  $core.List<$core.String> get taggedUserIds => $_getList(1);
}

/// Used for getting the tags of the current user, to manage their approval.
class GetTagsRequest extends $pb.GeneratedMessage {
  factory GetTagsRequest({
    $15.Moderation? moderation,
    $core.int? page,
  }) {
    final $result = create();
    if (moderation != null) {
      $result.moderation = moderation;
    }
    if (page != null) {
      $result.page = page;
    }
    return $result;
  }
  GetTagsRequest._() : super();
  factory GetTagsRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetTagsRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetTagsRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..e<$15.Moderation>(1, _omitFieldNames ? '' : 'moderation', $pb.PbFieldType.OE, defaultOrMaker: $15.Moderation.MODERATION_UNKNOWN, valueOf: $15.Moderation.valueOf, enumValues: $15.Moderation.values)
    ..a<$core.int>(2, _omitFieldNames ? '' : 'page', $pb.PbFieldType.OU3)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetTagsRequest clone() => GetTagsRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetTagsRequest copyWith(void Function(GetTagsRequest) updates) => super.copyWith((message) => updates(message as GetTagsRequest)) as GetTagsRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetTagsRequest create() => GetTagsRequest._();
  GetTagsRequest createEmptyInstance() => create();
  static $pb.PbList<GetTagsRequest> createRepeated() => $pb.PbList<GetTagsRequest>();
  @$core.pragma('dart2js:noInline')
  static GetTagsRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetTagsRequest>(create);
  static GetTagsRequest? _defaultInstance;

  /// Only return tags with this moderation (`PENDING`, `APPROVED` or `REJECTED`). Omit for all of them.
  @$pb.TagNumber(1)
  $15.Moderation get moderation => $_getN(0);
  @$pb.TagNumber(1)
  set moderation($15.Moderation v) { setField(1, v); }
  @$pb.TagNumber(1)
  $core.bool hasModeration() => $_has(0);
  @$pb.TagNumber(1)
  void clearModeration() => clearField(1);

  /// The page of results to return (50 per page). Defaults to 0.
  @$pb.TagNumber(2)
  $core.int get page => $_getIZ(1);
  @$pb.TagNumber(2)
  set page($core.int v) { $_setUnsignedInt32(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasPage() => $_has(1);
  @$pb.TagNumber(2)
  void clearPage() => clearField(2);
}

/// The current user's tags, newest first.
class GetTagsResponse extends $pb.GeneratedMessage {
  factory GetTagsResponse({
    $core.Iterable<Tag>? tags,
  }) {
    final $result = create();
    if (tags != null) {
      $result.tags.addAll(tags);
    }
    return $result;
  }
  GetTagsResponse._() : super();
  factory GetTagsResponse.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetTagsResponse.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetTagsResponse', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..pc<Tag>(1, _omitFieldNames ? '' : 'tags', $pb.PbFieldType.PM, subBuilder: Tag.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetTagsResponse clone() => GetTagsResponse()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetTagsResponse copyWith(void Function(GetTagsResponse) updates) => super.copyWith((message) => updates(message as GetTagsResponse)) as GetTagsResponse;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetTagsResponse create() => GetTagsResponse._();
  GetTagsResponse createEmptyInstance() => create();
  static $pb.PbList<GetTagsResponse> createRepeated() => $pb.PbList<GetTagsResponse>();
  @$core.pragma('dart2js:noInline')
  static GetTagsResponse getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetTagsResponse>(create);
  static GetTagsResponse? _defaultInstance;

  @$pb.TagNumber(1)
  $core.List<Tag> get tags => $_getList(0);
}

/// Syncs (cross-posts) a single Post to one SyncDestination.
class SyncPostRequest extends $pb.GeneratedMessage {
  factory SyncPostRequest({
    $core.String? postId,
    $core.String? syncDestinationId,
  }) {
    final $result = create();
    if (postId != null) {
      $result.postId = postId;
    }
    if (syncDestinationId != null) {
      $result.syncDestinationId = syncDestinationId;
    }
    return $result;
  }
  SyncPostRequest._() : super();
  factory SyncPostRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory SyncPostRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'SyncPostRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'postId')
    ..aOS(2, _omitFieldNames ? '' : 'syncDestinationId')
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  SyncPostRequest clone() => SyncPostRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  SyncPostRequest copyWith(void Function(SyncPostRequest) updates) => super.copyWith((message) => updates(message as SyncPostRequest)) as SyncPostRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static SyncPostRequest create() => SyncPostRequest._();
  SyncPostRequest createEmptyInstance() => create();
  static $pb.PbList<SyncPostRequest> createRepeated() => $pb.PbList<SyncPostRequest>();
  @$core.pragma('dart2js:noInline')
  static SyncPostRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<SyncPostRequest>(create);
  static SyncPostRequest? _defaultInstance;

  /// The Post to sync.
  @$pb.TagNumber(1)
  $core.String get postId => $_getSZ(0);
  @$pb.TagNumber(1)
  set postId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasPostId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPostId() => clearField(1);

  /// The SyncDestination to sync it to.
  @$pb.TagNumber(2)
  $core.String get syncDestinationId => $_getSZ(1);
  @$pb.TagNumber(2)
  set syncDestinationId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasSyncDestinationId() => $_has(1);
  @$pb.TagNumber(2)
  void clearSyncDestinationId() => clearField(2);
}

/// Removes a single Post's sync (cross-post) to one SyncDestination - the reverse of [`SyncPost`](#grpc-api-SyncPost).
/// Does not delete the post already made on the destination (e.g. the Facebook Page post), only the local sync record.
class DeletePostSyncDestinationRequest extends $pb.GeneratedMessage {
  factory DeletePostSyncDestinationRequest({
    $core.String? postId,
    $core.String? syncDestinationId,
  }) {
    final $result = create();
    if (postId != null) {
      $result.postId = postId;
    }
    if (syncDestinationId != null) {
      $result.syncDestinationId = syncDestinationId;
    }
    return $result;
  }
  DeletePostSyncDestinationRequest._() : super();
  factory DeletePostSyncDestinationRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory DeletePostSyncDestinationRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'DeletePostSyncDestinationRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'postId')
    ..aOS(2, _omitFieldNames ? '' : 'syncDestinationId')
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  DeletePostSyncDestinationRequest clone() => DeletePostSyncDestinationRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  DeletePostSyncDestinationRequest copyWith(void Function(DeletePostSyncDestinationRequest) updates) => super.copyWith((message) => updates(message as DeletePostSyncDestinationRequest)) as DeletePostSyncDestinationRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static DeletePostSyncDestinationRequest create() => DeletePostSyncDestinationRequest._();
  DeletePostSyncDestinationRequest createEmptyInstance() => create();
  static $pb.PbList<DeletePostSyncDestinationRequest> createRepeated() => $pb.PbList<DeletePostSyncDestinationRequest>();
  @$core.pragma('dart2js:noInline')
  static DeletePostSyncDestinationRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<DeletePostSyncDestinationRequest>(create);
  static DeletePostSyncDestinationRequest? _defaultInstance;

  /// The Post to un-sync.
  @$pb.TagNumber(1)
  $core.String get postId => $_getSZ(0);
  @$pb.TagNumber(1)
  set postId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasPostId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPostId() => clearField(1);

  /// The SyncDestination to un-sync it from.
  @$pb.TagNumber(2)
  $core.String get syncDestinationId => $_getSZ(1);
  @$pb.TagNumber(2)
  set syncDestinationId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasSyncDestinationId() => $_has(1);
  @$pb.TagNumber(2)
  void clearSyncDestinationId() => clearField(2);
}

/// A `GroupPost` is a cross-post of a [`Post`](#rellm-Post) to a [`Group`](#rellm-Group). It contains
/// information about the moderation of the post in the group, as well as
/// the time it was cross-posted and the user who did the cross-posting.
class GroupPost extends $pb.GeneratedMessage {
  factory GroupPost({
    $core.String? groupId,
    $core.String? postId,
  @$core.Deprecated('This field is deprecated.')
    $core.String? userId,
    $15.Moderation? groupModeration,
    $14.Timestamp? createdAt,
    $5.Author? sharedBy,
  }) {
    final $result = create();
    if (groupId != null) {
      $result.groupId = groupId;
    }
    if (postId != null) {
      $result.postId = postId;
    }
    if (userId != null) {
      // ignore: deprecated_member_use_from_same_package
      $result.userId = userId;
    }
    if (groupModeration != null) {
      $result.groupModeration = groupModeration;
    }
    if (createdAt != null) {
      $result.createdAt = createdAt;
    }
    if (sharedBy != null) {
      $result.sharedBy = sharedBy;
    }
    return $result;
  }
  GroupPost._() : super();
  factory GroupPost.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GroupPost.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GroupPost', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'groupId')
    ..aOS(2, _omitFieldNames ? '' : 'postId')
    ..aOS(3, _omitFieldNames ? '' : 'userId')
    ..e<$15.Moderation>(4, _omitFieldNames ? '' : 'groupModeration', $pb.PbFieldType.OE, defaultOrMaker: $15.Moderation.MODERATION_UNKNOWN, valueOf: $15.Moderation.valueOf, enumValues: $15.Moderation.values)
    ..aOM<$14.Timestamp>(5, _omitFieldNames ? '' : 'createdAt', subBuilder: $14.Timestamp.create)
    ..aOM<$5.Author>(6, _omitFieldNames ? '' : 'sharedBy', subBuilder: $5.Author.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GroupPost clone() => GroupPost()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GroupPost copyWith(void Function(GroupPost) updates) => super.copyWith((message) => updates(message as GroupPost)) as GroupPost;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GroupPost create() => GroupPost._();
  GroupPost createEmptyInstance() => create();
  static $pb.PbList<GroupPost> createRepeated() => $pb.PbList<GroupPost>();
  @$core.pragma('dart2js:noInline')
  static GroupPost getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GroupPost>(create);
  static GroupPost? _defaultInstance;

  /// The ID of the group this post is in.
  @$pb.TagNumber(1)
  $core.String get groupId => $_getSZ(0);
  @$pb.TagNumber(1)
  set groupId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasGroupId() => $_has(0);
  @$pb.TagNumber(1)
  void clearGroupId() => clearField(1);

  /// The ID of the post.
  @$pb.TagNumber(2)
  $core.String get postId => $_getSZ(1);
  @$pb.TagNumber(2)
  set postId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasPostId() => $_has(1);
  @$pb.TagNumber(2)
  void clearPostId() => clearField(2);

  /// **Deprecated.** Prefer to use `shared_by`. The ID of the user who cross-posted the post.
  @$core.Deprecated('This field is deprecated.')
  @$pb.TagNumber(3)
  $core.String get userId => $_getSZ(2);
  @$core.Deprecated('This field is deprecated.')
  @$pb.TagNumber(3)
  set userId($core.String v) { $_setString(2, v); }
  @$core.Deprecated('This field is deprecated.')
  @$pb.TagNumber(3)
  $core.bool hasUserId() => $_has(2);
  @$core.Deprecated('This field is deprecated.')
  @$pb.TagNumber(3)
  void clearUserId() => clearField(3);

  /// The moderation of the post in the group.
  @$pb.TagNumber(4)
  $15.Moderation get groupModeration => $_getN(3);
  @$pb.TagNumber(4)
  set groupModeration($15.Moderation v) { setField(4, v); }
  @$pb.TagNumber(4)
  $core.bool hasGroupModeration() => $_has(3);
  @$pb.TagNumber(4)
  void clearGroupModeration() => clearField(4);

  /// The time the post was cross-posted.
  @$pb.TagNumber(5)
  $14.Timestamp get createdAt => $_getN(4);
  @$pb.TagNumber(5)
  set createdAt($14.Timestamp v) { setField(5, v); }
  @$pb.TagNumber(5)
  $core.bool hasCreatedAt() => $_has(4);
  @$pb.TagNumber(5)
  void clearCreatedAt() => clearField(5);
  @$pb.TagNumber(5)
  $14.Timestamp ensureCreatedAt() => $_ensure(4);

  /// Author info for the user who cross-posted the post.
  @$pb.TagNumber(6)
  $5.Author get sharedBy => $_getN(5);
  @$pb.TagNumber(6)
  set sharedBy($5.Author v) { setField(6, v); }
  @$pb.TagNumber(6)
  $core.bool hasSharedBy() => $_has(5);
  @$pb.TagNumber(6)
  void clearSharedBy() => clearField(6);
  @$pb.TagNumber(6)
  $5.Author ensureSharedBy() => $_ensure(5);
}

/// A `UserPost` is a "direct share" of a [`Post`](#rellm-Post) to a [`User`](#rellm-User). Currently unused/unimplemented.
/// See also: [`DIRECT` `Visibility`](#rellm-Visibility).
class UserPost extends $pb.GeneratedMessage {
  factory UserPost({
    $core.String? userId,
    $core.String? postId,
    $14.Timestamp? createdAt,
  }) {
    final $result = create();
    if (userId != null) {
      $result.userId = userId;
    }
    if (postId != null) {
      $result.postId = postId;
    }
    if (createdAt != null) {
      $result.createdAt = createdAt;
    }
    return $result;
  }
  UserPost._() : super();
  factory UserPost.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory UserPost.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'UserPost', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'userId')
    ..aOS(2, _omitFieldNames ? '' : 'postId')
    ..aOM<$14.Timestamp>(3, _omitFieldNames ? '' : 'createdAt', subBuilder: $14.Timestamp.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  UserPost clone() => UserPost()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  UserPost copyWith(void Function(UserPost) updates) => super.copyWith((message) => updates(message as UserPost)) as UserPost;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static UserPost create() => UserPost._();
  UserPost createEmptyInstance() => create();
  static $pb.PbList<UserPost> createRepeated() => $pb.PbList<UserPost>();
  @$core.pragma('dart2js:noInline')
  static UserPost getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<UserPost>(create);
  static UserPost? _defaultInstance;

  /// The ID of the user the post is shared with.
  @$pb.TagNumber(1)
  $core.String get userId => $_getSZ(0);
  @$pb.TagNumber(1)
  set userId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasUserId() => $_has(0);
  @$pb.TagNumber(1)
  void clearUserId() => clearField(1);

  /// The ID of the post shared.
  @$pb.TagNumber(2)
  $core.String get postId => $_getSZ(1);
  @$pb.TagNumber(2)
  set postId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasPostId() => $_has(1);
  @$pb.TagNumber(2)
  void clearPostId() => clearField(2);

  /// The time the post was shared.
  @$pb.TagNumber(3)
  $14.Timestamp get createdAt => $_getN(2);
  @$pb.TagNumber(3)
  set createdAt($14.Timestamp v) { setField(3, v); }
  @$pb.TagNumber(3)
  $core.bool hasCreatedAt() => $_has(2);
  @$pb.TagNumber(3)
  void clearCreatedAt() => clearField(3);
  @$pb.TagNumber(3)
  $14.Timestamp ensureCreatedAt() => $_ensure(2);
}

/// Used for getting context about [`GroupPost`](#rellm-GroupPost)s of an existing [`Post`](#rellm-Post).
class GetGroupPostsRequest extends $pb.GeneratedMessage {
  factory GetGroupPostsRequest({
    $core.String? postId,
    $core.String? groupId,
  }) {
    final $result = create();
    if (postId != null) {
      $result.postId = postId;
    }
    if (groupId != null) {
      $result.groupId = groupId;
    }
    return $result;
  }
  GetGroupPostsRequest._() : super();
  factory GetGroupPostsRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetGroupPostsRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetGroupPostsRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOS(1, _omitFieldNames ? '' : 'postId')
    ..aOS(2, _omitFieldNames ? '' : 'groupId')
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetGroupPostsRequest clone() => GetGroupPostsRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetGroupPostsRequest copyWith(void Function(GetGroupPostsRequest) updates) => super.copyWith((message) => updates(message as GetGroupPostsRequest)) as GetGroupPostsRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetGroupPostsRequest create() => GetGroupPostsRequest._();
  GetGroupPostsRequest createEmptyInstance() => create();
  static $pb.PbList<GetGroupPostsRequest> createRepeated() => $pb.PbList<GetGroupPostsRequest>();
  @$core.pragma('dart2js:noInline')
  static GetGroupPostsRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetGroupPostsRequest>(create);
  static GetGroupPostsRequest? _defaultInstance;

  /// The ID of the post to get [`GroupPost`](#rellm-GroupPost)s for.
  @$pb.TagNumber(1)
  $core.String get postId => $_getSZ(0);
  @$pb.TagNumber(1)
  set postId($core.String v) { $_setString(0, v); }
  @$pb.TagNumber(1)
  $core.bool hasPostId() => $_has(0);
  @$pb.TagNumber(1)
  void clearPostId() => clearField(1);

  /// The ID of the group to get [`GroupPost`](#rellm-GroupPost)s for.
  @$pb.TagNumber(2)
  $core.String get groupId => $_getSZ(1);
  @$pb.TagNumber(2)
  set groupId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasGroupId() => $_has(1);
  @$pb.TagNumber(2)
  void clearGroupId() => clearField(2);
}

/// Used for getting context about [`GroupPost`](#rellm-GroupPost)s of an existing [`Post`](#rellm-Post).
class GetGroupPostsResponse extends $pb.GeneratedMessage {
  factory GetGroupPostsResponse({
    $core.Iterable<GroupPost>? groupPosts,
  }) {
    final $result = create();
    if (groupPosts != null) {
      $result.groupPosts.addAll(groupPosts);
    }
    return $result;
  }
  GetGroupPostsResponse._() : super();
  factory GetGroupPostsResponse.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetGroupPostsResponse.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetGroupPostsResponse', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..pc<GroupPost>(1, _omitFieldNames ? '' : 'groupPosts', $pb.PbFieldType.PM, subBuilder: GroupPost.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetGroupPostsResponse clone() => GetGroupPostsResponse()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetGroupPostsResponse copyWith(void Function(GetGroupPostsResponse) updates) => super.copyWith((message) => updates(message as GetGroupPostsResponse)) as GetGroupPostsResponse;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetGroupPostsResponse create() => GetGroupPostsResponse._();
  GetGroupPostsResponse createEmptyInstance() => create();
  static $pb.PbList<GetGroupPostsResponse> createRepeated() => $pb.PbList<GetGroupPostsResponse>();
  @$core.pragma('dart2js:noInline')
  static GetGroupPostsResponse getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetGroupPostsResponse>(create);
  static GetGroupPostsResponse? _defaultInstance;

  /// The [`GroupPost`](#rellm-GroupPost)s for the given [`Post`](#rellm-Post) or [`Group`](#rellm-Group).
  @$pb.TagNumber(1)
  $core.List<GroupPost> get groupPosts => $_getList(0);
}


const _omitFieldNames = $core.bool.fromEnvironment('protobuf.omit_field_names');
const _omitMessageNames = $core.bool.fromEnvironment('protobuf.omit_message_names');
