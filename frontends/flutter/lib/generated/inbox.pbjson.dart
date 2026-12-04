//
//  Generated code. Do not modify.
//  source: inbox.proto
//
// @dart = 2.12

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_final_fields
// ignore_for_file: unnecessary_import, unnecessary_this, unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use inboxEventKindDescriptor instead')
const InboxEventKind$json = {
  '1': 'InboxEventKind',
  '2': [
    {'1': 'INBOX_EVENT_KIND_UNSPECIFIED', '2': 0},
    {'1': 'INBOX_EVENT_KIND_MESSAGE', '2': 1},
    {'1': 'INBOX_EVENT_KIND_TAG', '2': 2},
    {'1': 'INBOX_EVENT_KIND_SUBSCRIPTION', '2': 3},
    {'1': 'INBOX_EVENT_KIND_FULFILLMENT', '2': 4},
  ],
};

/// Descriptor for `InboxEventKind`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List inboxEventKindDescriptor = $convert.base64Decode(
    'Cg5JbmJveEV2ZW50S2luZBIgChxJTkJPWF9FVkVOVF9LSU5EX1VOU1BFQ0lGSUVEEAASHAoYSU'
    '5CT1hfRVZFTlRfS0lORF9NRVNTQUdFEAESGAoUSU5CT1hfRVZFTlRfS0lORF9UQUcQAhIhCh1J'
    'TkJPWF9FVkVOVF9LSU5EX1NVQlNDUklQVElPThADEiAKHElOQk9YX0VWRU5UX0tJTkRfRlVMRk'
    'lMTE1FTlQQBA==');

@$core.Deprecated('Use getInboxRequestDescriptor instead')
const GetInboxRequest$json = {
  '1': 'GetInboxRequest',
};

/// Descriptor for `GetInboxRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List getInboxRequestDescriptor = $convert.base64Decode(
    'Cg9HZXRJbmJveFJlcXVlc3Q=');

@$core.Deprecated('Use inboxDescriptor instead')
const Inbox$json = {
  '1': 'Inbox',
  '2': [
    {'1': 'messages', '3': 1, '4': 3, '5': 11, '6': '.rellm.Message', '10': 'messages'},
    {'1': 'tags', '3': 2, '4': 3, '5': 11, '6': '.rellm.Tag', '10': 'tags'},
    {'1': 'friend_tag_moderation', '3': 3, '4': 1, '5': 14, '6': '.rellm.Moderation', '10': 'friendTagModeration'},
    {'1': 'subscriptions', '3': 4, '4': 3, '5': 11, '6': '.rellm.MarketSubscription', '10': 'subscriptions'},
    {'1': 'fulfillment_subscriptions', '3': 5, '4': 3, '5': 11, '6': '.rellm.MarketSubscription', '10': 'fulfillmentSubscriptions'},
  ],
};

/// Descriptor for `Inbox`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List inboxDescriptor = $convert.base64Decode(
    'CgVJbmJveBIqCghtZXNzYWdlcxgBIAMoCzIOLnJlbGxtLk1lc3NhZ2VSCG1lc3NhZ2VzEh4KBH'
    'RhZ3MYAiADKAsyCi5yZWxsbS5UYWdSBHRhZ3MSRQoVZnJpZW5kX3RhZ19tb2RlcmF0aW9uGAMg'
    'ASgOMhEucmVsbG0uTW9kZXJhdGlvblITZnJpZW5kVGFnTW9kZXJhdGlvbhI/Cg1zdWJzY3JpcH'
    'Rpb25zGAQgAygLMhkucmVsbG0uTWFya2V0U3Vic2NyaXB0aW9uUg1zdWJzY3JpcHRpb25zElYK'
    'GWZ1bGZpbGxtZW50X3N1YnNjcmlwdGlvbnMYBSADKAsyGS5yZWxsbS5NYXJrZXRTdWJzY3JpcH'
    'Rpb25SGGZ1bGZpbGxtZW50U3Vic2NyaXB0aW9ucw==');

@$core.Deprecated('Use inboxEventDescriptor instead')
const InboxEvent$json = {
  '1': 'InboxEvent',
  '2': [
    {'1': 'kind', '3': 1, '4': 1, '5': 14, '6': '.rellm.InboxEventKind', '10': 'kind'},
    {'1': 'entity_id', '3': 2, '4': 1, '5': 9, '10': 'entityId'},
    {'1': 'message', '3': 3, '4': 1, '5': 11, '6': '.rellm.Message', '9': 0, '10': 'message', '17': true},
    {'1': 'tag', '3': 4, '4': 1, '5': 11, '6': '.rellm.Tag', '9': 1, '10': 'tag', '17': true},
    {'1': 'subscription', '3': 5, '4': 1, '5': 11, '6': '.rellm.MarketSubscription', '9': 2, '10': 'subscription', '17': true},
    {'1': 'fulfillment_subscription', '3': 6, '4': 1, '5': 11, '6': '.rellm.MarketSubscription', '9': 3, '10': 'fulfillmentSubscription', '17': true},
  ],
  '8': [
    {'1': '_message'},
    {'1': '_tag'},
    {'1': '_subscription'},
    {'1': '_fulfillment_subscription'},
  ],
};

/// Descriptor for `InboxEvent`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List inboxEventDescriptor = $convert.base64Decode(
    'CgpJbmJveEV2ZW50EikKBGtpbmQYASABKA4yFS5yZWxsbS5JbmJveEV2ZW50S2luZFIEa2luZB'
    'IbCgllbnRpdHlfaWQYAiABKAlSCGVudGl0eUlkEi0KB21lc3NhZ2UYAyABKAsyDi5yZWxsbS5N'
    'ZXNzYWdlSABSB21lc3NhZ2WIAQESIQoDdGFnGAQgASgLMgoucmVsbG0uVGFnSAFSA3RhZ4gBAR'
    'JCCgxzdWJzY3JpcHRpb24YBSABKAsyGS5yZWxsbS5NYXJrZXRTdWJzY3JpcHRpb25IAlIMc3Vi'
    'c2NyaXB0aW9uiAEBElkKGGZ1bGZpbGxtZW50X3N1YnNjcmlwdGlvbhgGIAEoCzIZLnJlbGxtLk'
    '1hcmtldFN1YnNjcmlwdGlvbkgDUhdmdWxmaWxsbWVudFN1YnNjcmlwdGlvbogBAUIKCghfbWVz'
    'c2FnZUIGCgRfdGFnQg8KDV9zdWJzY3JpcHRpb25CGwoZX2Z1bGZpbGxtZW50X3N1YnNjcmlwdG'
    'lvbg==');

@$core.Deprecated('Use streamInboxRequestDescriptor instead')
const StreamInboxRequest$json = {
  '1': 'StreamInboxRequest',
  '2': [
    {'1': 'resume_from', '3': 1, '4': 1, '5': 11, '6': '.google.protobuf.Timestamp', '9': 0, '10': 'resumeFrom', '17': true},
  ],
  '8': [
    {'1': '_resume_from'},
  ],
};

/// Descriptor for `StreamInboxRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List streamInboxRequestDescriptor = $convert.base64Decode(
    'ChJTdHJlYW1JbmJveFJlcXVlc3QSQAoLcmVzdW1lX2Zyb20YASABKAsyGi5nb29nbGUucHJvdG'
    '9idWYuVGltZXN0YW1wSABSCnJlc3VtZUZyb22IAQFCDgoMX3Jlc3VtZV9mcm9t');

@$core.Deprecated('Use inboxFrameDescriptor instead')
const InboxFrame$json = {
  '1': 'InboxFrame',
  '2': [
    {'1': 'cursor', '3': 1, '4': 1, '5': 11, '6': '.google.protobuf.Timestamp', '10': 'cursor'},
    {'1': 'snapshot', '3': 2, '4': 1, '5': 11, '6': '.rellm.Inbox', '9': 0, '10': 'snapshot', '17': true},
    {'1': 'event', '3': 3, '4': 1, '5': 11, '6': '.rellm.InboxEvent', '9': 1, '10': 'event', '17': true},
  ],
  '8': [
    {'1': '_snapshot'},
    {'1': '_event'},
  ],
};

/// Descriptor for `InboxFrame`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List inboxFrameDescriptor = $convert.base64Decode(
    'CgpJbmJveEZyYW1lEjIKBmN1cnNvchgBIAEoCzIaLmdvb2dsZS5wcm90b2J1Zi5UaW1lc3RhbX'
    'BSBmN1cnNvchItCghzbmFwc2hvdBgCIAEoCzIMLnJlbGxtLkluYm94SABSCHNuYXBzaG90iAEB'
    'EiwKBWV2ZW50GAMgASgLMhEucmVsbG0uSW5ib3hFdmVudEgBUgVldmVudIgBAUILCglfc25hcH'
    'Nob3RCCAoGX2V2ZW50');

