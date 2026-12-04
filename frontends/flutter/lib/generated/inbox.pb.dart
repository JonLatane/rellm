//
//  Generated code. Do not modify.
//  source: inbox.proto
//
// @dart = 2.12

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_final_fields
// ignore_for_file: unnecessary_import, unnecessary_this, unused_import

import 'dart:core' as $core;

import 'package:protobuf/protobuf.dart' as $pb;

import 'google/protobuf/timestamp.pb.dart' as $15;
import 'inbox.pbenum.dart';
import 'market.pb.dart' as $13;
import 'messages.pb.dart' as $6;
import 'posts.pb.dart' as $9;
import 'visibility_moderation.pbenum.dart' as $16;

export 'inbox.pbenum.dart';

/// Request for [`GetInbox`](#grpc-api-GetInbox). Empty: the Inbox is always the caller's own.
class GetInboxRequest extends $pb.GeneratedMessage {
  factory GetInboxRequest() => create();
  GetInboxRequest._() : super();
  factory GetInboxRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory GetInboxRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'GetInboxRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  GetInboxRequest clone() => GetInboxRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  GetInboxRequest copyWith(void Function(GetInboxRequest) updates) => super.copyWith((message) => updates(message as GetInboxRequest)) as GetInboxRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static GetInboxRequest create() => GetInboxRequest._();
  GetInboxRequest createEmptyInstance() => create();
  static $pb.PbList<GetInboxRequest> createRepeated() => $pb.PbList<GetInboxRequest>();
  @$core.pragma('dart2js:noInline')
  static GetInboxRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<GetInboxRequest>(create);
  static GetInboxRequest? _defaultInstance;
}

/// A user's whole Inbox. *Which* parts are filled in depends on the user: `messages` is empty for an account without
/// `READ_PERSONAL_MESSAGES`/`READ_ALL_SYSTEM_MESSAGES` (or `ADMIN`), and `fulfillment_subscriptions` is only for Admins.
class Inbox extends $pb.GeneratedMessage {
  factory Inbox({
    $core.Iterable<$6.Message>? messages,
    $core.Iterable<$9.Tag>? tags,
    $16.Moderation? friendTagModeration,
    $core.Iterable<$13.MarketSubscription>? subscriptions,
    $core.Iterable<$13.MarketSubscription>? fulfillmentSubscriptions,
  }) {
    final $result = create();
    if (messages != null) {
      $result.messages.addAll(messages);
    }
    if (tags != null) {
      $result.tags.addAll(tags);
    }
    if (friendTagModeration != null) {
      $result.friendTagModeration = friendTagModeration;
    }
    if (subscriptions != null) {
      $result.subscriptions.addAll(subscriptions);
    }
    if (fulfillmentSubscriptions != null) {
      $result.fulfillmentSubscriptions.addAll(fulfillmentSubscriptions);
    }
    return $result;
  }
  Inbox._() : super();
  factory Inbox.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory Inbox.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'Inbox', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..pc<$6.Message>(1, _omitFieldNames ? '' : 'messages', $pb.PbFieldType.PM, subBuilder: $6.Message.create)
    ..pc<$9.Tag>(2, _omitFieldNames ? '' : 'tags', $pb.PbFieldType.PM, subBuilder: $9.Tag.create)
    ..e<$16.Moderation>(3, _omitFieldNames ? '' : 'friendTagModeration', $pb.PbFieldType.OE, defaultOrMaker: $16.Moderation.MODERATION_UNKNOWN, valueOf: $16.Moderation.valueOf, enumValues: $16.Moderation.values)
    ..pc<$13.MarketSubscription>(4, _omitFieldNames ? '' : 'subscriptions', $pb.PbFieldType.PM, subBuilder: $13.MarketSubscription.create)
    ..pc<$13.MarketSubscription>(5, _omitFieldNames ? '' : 'fulfillmentSubscriptions', $pb.PbFieldType.PM, subBuilder: $13.MarketSubscription.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  Inbox clone() => Inbox()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  Inbox copyWith(void Function(Inbox) updates) => super.copyWith((message) => updates(message as Inbox)) as Inbox;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static Inbox create() => Inbox._();
  Inbox createEmptyInstance() => create();
  static $pb.PbList<Inbox> createRepeated() => $pb.PbList<Inbox>();
  @$core.pragma('dart2js:noInline')
  static Inbox getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<Inbox>(create);
  static Inbox? _defaultInstance;

  /// The newest Messages (up to 200, newest first) the user may list: their own (`PERSONAL_MESSAGES`) -- or, for an account that
  /// may only read `ALL_SYSTEM_MESSAGES`, every Message on the server. See [`GetMessages`](#grpc-api-GetMessages), whose first page this is.
  @$pb.TagNumber(1)
  $core.List<$6.Message> get messages => $_getList(0);

  /// The user's Tags (see [`GetTags`](#grpc-api-GetTags)), with each tagged `post` where the user can see it: every `PENDING` one (up to 100)
  /// and the most recent others (up to 50), newest first. A tag changed later arrives as an event, whatever its moderation.
  @$pb.TagNumber(2)
  $core.List<$9.Tag> get tags => $_getList(1);

  /// The user's `User.friend_tag_moderation`. Sent in the snapshot only: it changes when the user changes it themself.
  @$pb.TagNumber(3)
  $16.Moderation get friendTagModeration => $_getN(2);
  @$pb.TagNumber(3)
  set friendTagModeration($16.Moderation v) { setField(3, v); }
  @$pb.TagNumber(3)
  $core.bool hasFriendTagModeration() => $_has(2);
  @$pb.TagNumber(3)
  void clearFriendTagModeration() => clearField(3);

  /// The user's own subscriptions, newest first (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_PURCHASE`) -- each with its fulfillment
  /// chat, which is how the user and the host admins talk about it. Unread notes are counted against `notes_last_read`.
  @$pb.TagNumber(4)
  $core.List<$13.MarketSubscription> get subscriptions => $_getList(3);

  /// Admins only: *every* subscription of every type and buyer, oldest first (`GET_MARKET_SUBSCRIPTIONS_REQUEST_FOR_ALL_ADMIN`),
  /// each with `admin_notes_last_read` set to the requesting Admin's own read marker.
  @$pb.TagNumber(5)
  $core.List<$13.MarketSubscription> get fulfillmentSubscriptions => $_getList(4);
}

/// One change to one entity of the Inbox -- see [`Inbox`](#rellm-Inbox) on how a client applies it.
class InboxEvent extends $pb.GeneratedMessage {
  factory InboxEvent({
    InboxEventKind? kind,
    $core.String? entityId,
    $6.Message? message,
    $9.Tag? tag,
    $13.MarketSubscription? subscription,
    $13.MarketSubscription? fulfillmentSubscription,
  }) {
    final $result = create();
    if (kind != null) {
      $result.kind = kind;
    }
    if (entityId != null) {
      $result.entityId = entityId;
    }
    if (message != null) {
      $result.message = message;
    }
    if (tag != null) {
      $result.tag = tag;
    }
    if (subscription != null) {
      $result.subscription = subscription;
    }
    if (fulfillmentSubscription != null) {
      $result.fulfillmentSubscription = fulfillmentSubscription;
    }
    return $result;
  }
  InboxEvent._() : super();
  factory InboxEvent.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory InboxEvent.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'InboxEvent', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..e<InboxEventKind>(1, _omitFieldNames ? '' : 'kind', $pb.PbFieldType.OE, defaultOrMaker: InboxEventKind.INBOX_EVENT_KIND_UNSPECIFIED, valueOf: InboxEventKind.valueOf, enumValues: InboxEventKind.values)
    ..aOS(2, _omitFieldNames ? '' : 'entityId')
    ..aOM<$6.Message>(3, _omitFieldNames ? '' : 'message', subBuilder: $6.Message.create)
    ..aOM<$9.Tag>(4, _omitFieldNames ? '' : 'tag', subBuilder: $9.Tag.create)
    ..aOM<$13.MarketSubscription>(5, _omitFieldNames ? '' : 'subscription', subBuilder: $13.MarketSubscription.create)
    ..aOM<$13.MarketSubscription>(6, _omitFieldNames ? '' : 'fulfillmentSubscription', subBuilder: $13.MarketSubscription.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  InboxEvent clone() => InboxEvent()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  InboxEvent copyWith(void Function(InboxEvent) updates) => super.copyWith((message) => updates(message as InboxEvent)) as InboxEvent;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static InboxEvent create() => InboxEvent._();
  InboxEvent createEmptyInstance() => create();
  static $pb.PbList<InboxEvent> createRepeated() => $pb.PbList<InboxEvent>();
  @$core.pragma('dart2js:noInline')
  static InboxEvent getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<InboxEvent>(create);
  static InboxEvent? _defaultInstance;

  @$pb.TagNumber(1)
  InboxEventKind get kind => $_getN(0);
  @$pb.TagNumber(1)
  set kind(InboxEventKind v) { setField(1, v); }
  @$pb.TagNumber(1)
  $core.bool hasKind() => $_has(0);
  @$pb.TagNumber(1)
  void clearKind() => clearField(1);

  /// The changed entity's ID: the `Message.id`, the tagged post's ID (`Tag.post_id`), or the `MarketSubscription.id`.
  @$pb.TagNumber(2)
  $core.String get entityId => $_getSZ(1);
  @$pb.TagNumber(2)
  set entityId($core.String v) { $_setString(1, v); }
  @$pb.TagNumber(2)
  $core.bool hasEntityId() => $_has(1);
  @$pb.TagNumber(2)
  void clearEntityId() => clearField(2);

  /// Exactly the field `kind` names carries the entity as the user may see it *now*. If that field is unset the entity is gone
  /// (deleted, or no longer visible to the user): remove whatever the client holds under `entity_id`.
  @$pb.TagNumber(3)
  $6.Message get message => $_getN(2);
  @$pb.TagNumber(3)
  set message($6.Message v) { setField(3, v); }
  @$pb.TagNumber(3)
  $core.bool hasMessage() => $_has(2);
  @$pb.TagNumber(3)
  void clearMessage() => clearField(3);
  @$pb.TagNumber(3)
  $6.Message ensureMessage() => $_ensure(2);

  @$pb.TagNumber(4)
  $9.Tag get tag => $_getN(3);
  @$pb.TagNumber(4)
  set tag($9.Tag v) { setField(4, v); }
  @$pb.TagNumber(4)
  $core.bool hasTag() => $_has(3);
  @$pb.TagNumber(4)
  void clearTag() => clearField(4);
  @$pb.TagNumber(4)
  $9.Tag ensureTag() => $_ensure(3);

  @$pb.TagNumber(5)
  $13.MarketSubscription get subscription => $_getN(4);
  @$pb.TagNumber(5)
  set subscription($13.MarketSubscription v) { setField(5, v); }
  @$pb.TagNumber(5)
  $core.bool hasSubscription() => $_has(4);
  @$pb.TagNumber(5)
  void clearSubscription() => clearField(5);
  @$pb.TagNumber(5)
  $13.MarketSubscription ensureSubscription() => $_ensure(4);

  @$pb.TagNumber(6)
  $13.MarketSubscription get fulfillmentSubscription => $_getN(5);
  @$pb.TagNumber(6)
  set fulfillmentSubscription($13.MarketSubscription v) { setField(6, v); }
  @$pb.TagNumber(6)
  $core.bool hasFulfillmentSubscription() => $_has(5);
  @$pb.TagNumber(6)
  void clearFulfillmentSubscription() => clearField(6);
  @$pb.TagNumber(6)
  $13.MarketSubscription ensureFulfillmentSubscription() => $_ensure(5);
}

/// Request for [`StreamInbox`](#grpc-api-StreamInbox).
class StreamInboxRequest extends $pb.GeneratedMessage {
  factory StreamInboxRequest({
    $15.Timestamp? resumeFrom,
  }) {
    final $result = create();
    if (resumeFrom != null) {
      $result.resumeFrom = resumeFrom;
    }
    return $result;
  }
  StreamInboxRequest._() : super();
  factory StreamInboxRequest.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory StreamInboxRequest.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'StreamInboxRequest', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOM<$15.Timestamp>(1, _omitFieldNames ? '' : 'resumeFrom', subBuilder: $15.Timestamp.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  StreamInboxRequest clone() => StreamInboxRequest()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  StreamInboxRequest copyWith(void Function(StreamInboxRequest) updates) => super.copyWith((message) => updates(message as StreamInboxRequest)) as StreamInboxRequest;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static StreamInboxRequest create() => StreamInboxRequest._();
  StreamInboxRequest createEmptyInstance() => create();
  static $pb.PbList<StreamInboxRequest> createRepeated() => $pb.PbList<StreamInboxRequest>();
  @$core.pragma('dart2js:noInline')
  static StreamInboxRequest getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<StreamInboxRequest>(create);
  static StreamInboxRequest? _defaultInstance;

  /// The `InboxFrame.cursor` of the last frame the client received on a previous stream. If it is recent enough, the stream skips the
  /// snapshot and replays only the events since. Omit it for a first connection (or when the client has dropped its state).
  @$pb.TagNumber(1)
  $15.Timestamp get resumeFrom => $_getN(0);
  @$pb.TagNumber(1)
  set resumeFrom($15.Timestamp v) { setField(1, v); }
  @$pb.TagNumber(1)
  $core.bool hasResumeFrom() => $_has(0);
  @$pb.TagNumber(1)
  void clearResumeFrom() => clearField(1);
  @$pb.TagNumber(1)
  $15.Timestamp ensureResumeFrom() => $_ensure(0);
}

/// One message of the [`StreamInbox`](#grpc-api-StreamInbox) stream: a snapshot, an event, or (neither field set) a heartbeat.
class InboxFrame extends $pb.GeneratedMessage {
  factory InboxFrame({
    $15.Timestamp? cursor,
    Inbox? snapshot,
    InboxEvent? event,
  }) {
    final $result = create();
    if (cursor != null) {
      $result.cursor = cursor;
    }
    if (snapshot != null) {
      $result.snapshot = snapshot;
    }
    if (event != null) {
      $result.event = event;
    }
    return $result;
  }
  InboxFrame._() : super();
  factory InboxFrame.fromBuffer($core.List<$core.int> i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromBuffer(i, r);
  factory InboxFrame.fromJson($core.String i, [$pb.ExtensionRegistry r = $pb.ExtensionRegistry.EMPTY]) => create()..mergeFromJson(i, r);

  static final $pb.BuilderInfo _i = $pb.BuilderInfo(_omitMessageNames ? '' : 'InboxFrame', package: const $pb.PackageName(_omitMessageNames ? '' : 'rellm'), createEmptyInstance: create)
    ..aOM<$15.Timestamp>(1, _omitFieldNames ? '' : 'cursor', subBuilder: $15.Timestamp.create)
    ..aOM<Inbox>(2, _omitFieldNames ? '' : 'snapshot', subBuilder: Inbox.create)
    ..aOM<InboxEvent>(3, _omitFieldNames ? '' : 'event', subBuilder: InboxEvent.create)
    ..hasRequiredFields = false
  ;

  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.deepCopy] instead. '
  'Will be removed in next major version')
  InboxFrame clone() => InboxFrame()..mergeFromMessage(this);
  @$core.Deprecated(
  'Using this can add significant overhead to your binary. '
  'Use [GeneratedMessageGenericExtensions.rebuild] instead. '
  'Will be removed in next major version')
  InboxFrame copyWith(void Function(InboxFrame) updates) => super.copyWith((message) => updates(message as InboxFrame)) as InboxFrame;

  $pb.BuilderInfo get info_ => _i;

  @$core.pragma('dart2js:noInline')
  static InboxFrame create() => InboxFrame._();
  InboxFrame createEmptyInstance() => create();
  static $pb.PbList<InboxFrame> createRepeated() => $pb.PbList<InboxFrame>();
  @$core.pragma('dart2js:noInline')
  static InboxFrame getDefault() => _defaultInstance ??= $pb.GeneratedMessage.$_defaultFor<InboxFrame>(create);
  static InboxFrame? _defaultInstance;

  /// Everything up to this moment has been delivered. Keep the latest to resume from.
  @$pb.TagNumber(1)
  $15.Timestamp get cursor => $_getN(0);
  @$pb.TagNumber(1)
  set cursor($15.Timestamp v) { setField(1, v); }
  @$pb.TagNumber(1)
  $core.bool hasCursor() => $_has(0);
  @$pb.TagNumber(1)
  void clearCursor() => clearField(1);
  @$pb.TagNumber(1)
  $15.Timestamp ensureCursor() => $_ensure(0);

  /// The whole Inbox: replace everything held. Always the first frame unless the stream resumed.
  @$pb.TagNumber(2)
  Inbox get snapshot => $_getN(1);
  @$pb.TagNumber(2)
  set snapshot(Inbox v) { setField(2, v); }
  @$pb.TagNumber(2)
  $core.bool hasSnapshot() => $_has(1);
  @$pb.TagNumber(2)
  void clearSnapshot() => clearField(2);
  @$pb.TagNumber(2)
  Inbox ensureSnapshot() => $_ensure(1);

  /// One change to apply.
  @$pb.TagNumber(3)
  InboxEvent get event => $_getN(2);
  @$pb.TagNumber(3)
  set event(InboxEvent v) { setField(3, v); }
  @$pb.TagNumber(3)
  $core.bool hasEvent() => $_has(2);
  @$pb.TagNumber(3)
  void clearEvent() => clearField(3);
  @$pb.TagNumber(3)
  InboxEvent ensureEvent() => $_ensure(2);
}


const _omitFieldNames = $core.bool.fromEnvironment('protobuf.omit_field_names');
const _omitMessageNames = $core.bool.fromEnvironment('protobuf.omit_message_names');
