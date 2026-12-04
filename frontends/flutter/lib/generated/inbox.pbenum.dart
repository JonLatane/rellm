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

/// Which part of the Inbox an [`InboxEvent`](#rellm-InboxEvent) is about.
class InboxEventKind extends $pb.ProtobufEnum {
  static const InboxEventKind INBOX_EVENT_KIND_UNSPECIFIED = InboxEventKind._(0, _omitEnumNames ? '' : 'INBOX_EVENT_KIND_UNSPECIFIED');
  static const InboxEventKind INBOX_EVENT_KIND_MESSAGE = InboxEventKind._(1, _omitEnumNames ? '' : 'INBOX_EVENT_KIND_MESSAGE');
  static const InboxEventKind INBOX_EVENT_KIND_TAG = InboxEventKind._(2, _omitEnumNames ? '' : 'INBOX_EVENT_KIND_TAG');
  static const InboxEventKind INBOX_EVENT_KIND_SUBSCRIPTION = InboxEventKind._(3, _omitEnumNames ? '' : 'INBOX_EVENT_KIND_SUBSCRIPTION');
  static const InboxEventKind INBOX_EVENT_KIND_FULFILLMENT = InboxEventKind._(4, _omitEnumNames ? '' : 'INBOX_EVENT_KIND_FULFILLMENT');

  static const $core.List<InboxEventKind> values = <InboxEventKind> [
    INBOX_EVENT_KIND_UNSPECIFIED,
    INBOX_EVENT_KIND_MESSAGE,
    INBOX_EVENT_KIND_TAG,
    INBOX_EVENT_KIND_SUBSCRIPTION,
    INBOX_EVENT_KIND_FULFILLMENT,
  ];

  static final $core.Map<$core.int, InboxEventKind> _byValue = $pb.ProtobufEnum.initByValue(values);
  static InboxEventKind? valueOf($core.int value) => _byValue[value];

  const InboxEventKind._($core.int v, $core.String n) : super(v, n);
}


const _omitEnumNames = $core.bool.fromEnvironment('protobuf.omit_enum_names');
