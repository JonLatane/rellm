//
//  Generated code. Do not modify.
//  source: server_configuration.proto
//
// @dart = 2.12

// ignore_for_file: annotate_overrides, camel_case_types, comment_references
// ignore_for_file: constant_identifier_names, library_prefixes
// ignore_for_file: non_constant_identifier_names, prefer_final_fields
// ignore_for_file: unnecessary_import, unnecessary_this, unused_import

import 'dart:convert' as $convert;
import 'dart:core' as $core;
import 'dart:typed_data' as $typed_data;

@$core.Deprecated('Use clusterResourceDescriptor instead')
const ClusterResource$json = {
  '1': 'ClusterResource',
  '2': [
    {'1': 'CLUSTER_RESOURCE_BROWSER', '2': 0},
    {'1': 'CLUSTER_RESOURCE_FFMPEG', '2': 1},
    {'1': 'CLUSTER_RESOURCE_IMAGEMAGICK', '2': 2},
  ],
  '4': [
    {'1': 3, '2': 3},
  ],
};

/// Descriptor for `ClusterResource`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List clusterResourceDescriptor = $convert.base64Decode(
    'Cg9DbHVzdGVyUmVzb3VyY2USHAoYQ0xVU1RFUl9SRVNPVVJDRV9CUk9XU0VSEAASGwoXQ0xVU1'
    'RFUl9SRVNPVVJDRV9GRk1QRUcQARIgChxDTFVTVEVSX1JFU09VUkNFX0lNQUdFTUFHSUNLEAIi'
    'BAgDEAM=');

@$core.Deprecated('Use authenticationFeatureDescriptor instead')
const AuthenticationFeature$json = {
  '1': 'AuthenticationFeature',
  '2': [
    {'1': 'AUTHENTICATION_FEATURE_UNKNOWN', '2': 0},
    {'1': 'CREATE_ACCOUNT_WITH_PASSWORD', '2': 1},
    {'1': 'CREATE_ACCOUNT_WITH_SMS', '2': 2},
    {'1': 'CREATE_ACCOUNT_WITH_EMAIL', '2': 3},
    {'1': 'LOGIN_WITH_PASSWORD', '2': 11},
    {'1': 'LOGIN_WITH_SMS', '2': 12},
    {'1': 'LOGIN_WITH_EMAIL', '2': 13},
  ],
};

/// Descriptor for `AuthenticationFeature`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List authenticationFeatureDescriptor = $convert.base64Decode(
    'ChVBdXRoZW50aWNhdGlvbkZlYXR1cmUSIgoeQVVUSEVOVElDQVRJT05fRkVBVFVSRV9VTktOT1'
    'dOEAASIAocQ1JFQVRFX0FDQ09VTlRfV0lUSF9QQVNTV09SRBABEhsKF0NSRUFURV9BQ0NPVU5U'
    'X1dJVEhfU01TEAISHQoZQ1JFQVRFX0FDQ09VTlRfV0lUSF9FTUFJTBADEhcKE0xPR0lOX1dJVE'
    'hfUEFTU1dPUkQQCxISCg5MT0dJTl9XSVRIX1NNUxAMEhQKEExPR0lOX1dJVEhfRU1BSUwQDQ==');

@$core.Deprecated('Use defaultPostsSortDescriptor instead')
const DefaultPostsSort$json = {
  '1': 'DefaultPostsSort',
  '2': [
    {'1': 'DEFAULT_POSTS_SORT_RECENT', '2': 0},
    {'1': 'DEFAULT_POSTS_SORT_POPULAR', '2': 1},
    {'1': 'DEFAULT_POSTS_SORT_FOLLOWING', '2': 2},
  ],
};

/// Descriptor for `DefaultPostsSort`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List defaultPostsSortDescriptor = $convert.base64Decode(
    'ChBEZWZhdWx0UG9zdHNTb3J0Eh0KGURFRkFVTFRfUE9TVFNfU09SVF9SRUNFTlQQABIeChpERU'
    'ZBVUxUX1BPU1RTX1NPUlRfUE9QVUxBUhABEiAKHERFRkFVTFRfUE9TVFNfU09SVF9GT0xMT1dJ'
    'TkcQAg==');

@$core.Deprecated('Use calendarDisplayModeDescriptor instead')
const CalendarDisplayMode$json = {
  '1': 'CalendarDisplayMode',
  '2': [
    {'1': 'CALENDAR_DISPLAY_WEEK', '2': 0},
    {'1': 'CALENDAR_DISPLAY_MONTH', '2': 1},
    {'1': 'CALENDAR_DISPLAY_DAY', '2': 3},
  ],
};

/// Descriptor for `CalendarDisplayMode`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List calendarDisplayModeDescriptor = $convert.base64Decode(
    'ChNDYWxlbmRhckRpc3BsYXlNb2RlEhkKFUNBTEVOREFSX0RJU1BMQVlfV0VFSxAAEhoKFkNBTE'
    'VOREFSX0RJU1BMQVlfTU9OVEgQARIYChRDQUxFTkRBUl9ESVNQTEFZX0RBWRAD');

@$core.Deprecated('Use privateUserStrategyDescriptor instead')
const PrivateUserStrategy$json = {
  '1': 'PrivateUserStrategy',
  '2': [
    {'1': 'ACCOUNT_IS_FROZEN', '2': 0},
    {'1': 'LIMITED_CREEPINESS', '2': 1},
    {'1': 'LET_ME_CREEP_ON_PPL', '2': 2},
  ],
};

/// Descriptor for `PrivateUserStrategy`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List privateUserStrategyDescriptor = $convert.base64Decode(
    'ChNQcml2YXRlVXNlclN0cmF0ZWd5EhUKEUFDQ09VTlRfSVNfRlJPWkVOEAASFgoSTElNSVRFRF'
    '9DUkVFUElORVNTEAESFwoTTEVUX01FX0NSRUVQX09OX1BQTBAC');

@$core.Deprecated('Use webUserInterfaceDescriptor instead')
const WebUserInterface$json = {
  '1': 'WebUserInterface',
  '2': [
    {'1': 'FLUTTER_WEB', '2': 0},
    {
      '1': 'HANDLEBARS_TEMPLATES',
      '2': 1,
      '3': {'1': true},
    },
    {'1': 'REACT_TAMAGUI', '2': 2},
    {'1': 'ELM_SPA', '2': 3},
  ],
};

/// Descriptor for `WebUserInterface`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List webUserInterfaceDescriptor = $convert.base64Decode(
    'ChBXZWJVc2VySW50ZXJmYWNlEg8KC0ZMVVRURVJfV0VCEAASHAoUSEFORExFQkFSU19URU1QTE'
    'FURVMQARoCCAESEQoNUkVBQ1RfVEFNQUdVSRACEgsKB0VMTV9TUEEQAw==');

@$core.Deprecated('Use navigationTabStyleDescriptor instead')
const NavigationTabStyle$json = {
  '1': 'NavigationTabStyle',
  '2': [
    {'1': 'NAVIGATION_TAB_ICON_ONLY', '2': 0},
    {'1': 'NAVIGATION_TAB_TEXT_ONLY', '2': 1},
    {'1': 'NAVIGATION_TAB_ICON_AND_TEXT_BELOW', '2': 2},
    {'1': 'NAVIGATION_TAB_ICON_AND_TEXT_RIGHT', '2': 3},
  ],
};

/// Descriptor for `NavigationTabStyle`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List navigationTabStyleDescriptor = $convert.base64Decode(
    'ChJOYXZpZ2F0aW9uVGFiU3R5bGUSHAoYTkFWSUdBVElPTl9UQUJfSUNPTl9PTkxZEAASHAoYTk'
    'FWSUdBVElPTl9UQUJfVEVYVF9PTkxZEAESJgoiTkFWSUdBVElPTl9UQUJfSUNPTl9BTkRfVEVY'
    'VF9CRUxPVxACEiYKIk5BVklHQVRJT05fVEFCX0lDT05fQU5EX1RFWFRfUklHSFQQAw==');

@$core.Deprecated('Use navigationTabDescriptor instead')
const NavigationTab$json = {
  '1': 'NavigationTab',
  '2': [
    {'1': 'HOME_TAB', '2': 0},
    {'1': 'EVENTS_TAB', '2': 10},
    {'1': 'POSTS_TAB', '2': 11},
    {'1': 'PEOPLE_TAB', '2': 12},
    {'1': 'ABOUT_TAB', '2': 15},
    {'1': 'MARKET_TAB', '2': 16},
    {'1': 'MEDIA_TAB', '2': 17},
    {'1': 'VIDEO_TAB', '2': 18},
    {'1': 'AUDIO_TAB', '2': 19},
    {'1': 'IMAGES_TAB', '2': 20},
  ],
};

/// Descriptor for `NavigationTab`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List navigationTabDescriptor = $convert.base64Decode(
    'Cg1OYXZpZ2F0aW9uVGFiEgwKCEhPTUVfVEFCEAASDgoKRVZFTlRTX1RBQhAKEg0KCVBPU1RTX1'
    'RBQhALEg4KClBFT1BMRV9UQUIQDBINCglBQk9VVF9UQUIQDxIOCgpNQVJLRVRfVEFCEBASDQoJ'
    'TUVESUFfVEFCEBESDQoJVklERU9fVEFCEBISDQoJQVVESU9fVEFCEBMSDgoKSU1BR0VTX1RBQh'
    'AU');

@$core.Deprecated('Use contactProtocolDescriptor instead')
const ContactProtocol$json = {
  '1': 'ContactProtocol',
  '2': [
    {'1': 'CONTACT_PROTOCOL_TEL', '2': 0},
    {'1': 'CONTACT_PROTOCOL_MAILTO', '2': 1},
  ],
};

/// Descriptor for `ContactProtocol`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List contactProtocolDescriptor = $convert.base64Decode(
    'Cg9Db250YWN0UHJvdG9jb2wSGAoUQ09OVEFDVF9QUk9UT0NPTF9URUwQABIbChdDT05UQUNUX1'
    'BST1RPQ09MX01BSUxUTxAB');

@$core.Deprecated('Use contactVerificationAPIDescriptor instead')
const ContactVerificationAPI$json = {
  '1': 'ContactVerificationAPI',
  '2': [
    {'1': 'CONTACT_VERIFICATION_API_TWILIO', '2': 0},
    {'1': 'CONTACT_VERIFICATION_API_BIRD', '2': 1},
    {'1': 'CONTACT_VERIFICATION_API_TELNYX', '2': 2},
  ],
};

/// Descriptor for `ContactVerificationAPI`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List contactVerificationAPIDescriptor = $convert.base64Decode(
    'ChZDb250YWN0VmVyaWZpY2F0aW9uQVBJEiMKH0NPTlRBQ1RfVkVSSUZJQ0FUSU9OX0FQSV9UV0'
    'lMSU8QABIhCh1DT05UQUNUX1ZFUklGSUNBVElPTl9BUElfQklSRBABEiMKH0NPTlRBQ1RfVkVS'
    'SUZJQ0FUSU9OX0FQSV9URUxOWVgQAg==');

@$core.Deprecated('Use emailVerificationAPIDescriptor instead')
const EmailVerificationAPI$json = {
  '1': 'EmailVerificationAPI',
  '2': [
    {'1': 'EMAIL_VERIFICATION_API_POSTMARK', '2': 0},
    {'1': 'EMAIL_VERIFICATION_API_SENDGRID', '2': 1},
    {'1': 'EMAIL_VERIFICATION_API_MAILGUN', '2': 2},
    {'1': 'EMAIL_VERIFICATION_API_STALWART', '2': 3},
  ],
};

/// Descriptor for `EmailVerificationAPI`. Decode as a `google.protobuf.EnumDescriptorProto`.
final $typed_data.Uint8List emailVerificationAPIDescriptor = $convert.base64Decode(
    'ChRFbWFpbFZlcmlmaWNhdGlvbkFQSRIjCh9FTUFJTF9WRVJJRklDQVRJT05fQVBJX1BPU1RNQV'
    'JLEAASIwofRU1BSUxfVkVSSUZJQ0FUSU9OX0FQSV9TRU5ER1JJRBABEiIKHkVNQUlMX1ZFUklG'
    'SUNBVElPTl9BUElfTUFJTEdVThACEiMKH0VNQUlMX1ZFUklGSUNBVElPTl9BUElfU1RBTFdBUl'
    'QQAw==');

@$core.Deprecated('Use serverConfigurationDescriptor instead')
const ServerConfiguration$json = {
  '1': 'ServerConfiguration',
  '2': [
    {'1': 'server_info', '3': 1, '4': 1, '5': 11, '6': '.rellm.ServerInfo', '9': 0, '10': 'serverInfo', '17': true},
    {'1': 'federation_info', '3': 2, '4': 1, '5': 11, '6': '.rellm.FederationInfo', '9': 1, '10': 'federationInfo', '17': true},
    {'1': 'anonymous_user_permissions', '3': 10, '4': 3, '5': 14, '6': '.rellm.Permission', '10': 'anonymousUserPermissions'},
    {'1': 'default_user_permissions', '3': 11, '4': 3, '5': 14, '6': '.rellm.Permission', '10': 'defaultUserPermissions'},
    {'1': 'basic_user_permissions', '3': 12, '4': 3, '5': 14, '6': '.rellm.Permission', '10': 'basicUserPermissions'},
    {'1': 'custom_tabs', '3': 19, '4': 1, '5': 11, '6': '.rellm.CustomNavigationTabSet', '9': 2, '10': 'customTabs', '17': true},
    {'1': 'people_settings', '3': 20, '4': 1, '5': 11, '6': '.rellm.FeatureSettings', '10': 'peopleSettings'},
    {'1': 'group_settings', '3': 21, '4': 1, '5': 11, '6': '.rellm.FeatureSettings', '10': 'groupSettings'},
    {'1': 'post_settings', '3': 22, '4': 1, '5': 11, '6': '.rellm.PostSettings', '10': 'postSettings'},
    {'1': 'event_settings', '3': 23, '4': 1, '5': 11, '6': '.rellm.EventSettings', '10': 'eventSettings'},
    {'1': 'media_settings', '3': 24, '4': 1, '5': 11, '6': '.rellm.MediaSettings', '10': 'mediaSettings'},
    {'1': 'market_settings', '3': 25, '4': 1, '5': 11, '6': '.rellm.MarketSettings', '10': 'marketSettings'},
    {'1': 'search_settings', '3': 28, '4': 1, '5': 11, '6': '.rellm.SearchSettings', '10': 'searchSettings'},
    {'1': 'external_cdn_config', '3': 90, '4': 1, '5': 11, '6': '.rellm.ExternalCDNConfig', '9': 3, '10': 'externalCdnConfig', '17': true},
    {'1': 'cluster_resources', '3': 91, '4': 1, '5': 11, '6': '.rellm.ClusterResources', '9': 4, '10': 'clusterResources', '17': true},
    {'1': 'private_user_strategy', '3': 100, '4': 1, '5': 14, '6': '.rellm.PrivateUserStrategy', '10': 'privateUserStrategy'},
    {'1': 'authentication_features', '3': 101, '4': 3, '5': 14, '6': '.rellm.AuthenticationFeature', '10': 'authenticationFeatures'},
    {'1': 'web_push_config', '3': 110, '4': 1, '5': 11, '6': '.rellm.WebPushConfig', '9': 5, '10': 'webPushConfig', '17': true},
    {'1': 'supported_contact_protocols', '3': 119, '4': 3, '5': 14, '6': '.rellm.ContactProtocol', '10': 'supportedContactProtocols'},
    {'1': 'preferred_verification_apis', '3': 120, '4': 3, '5': 14, '6': '.rellm.ContactVerificationAPI', '10': 'preferredVerificationApis'},
    {'1': 'available_verification_apis', '3': 121, '4': 3, '5': 14, '6': '.rellm.ContactVerificationAPI', '10': 'availableVerificationApis'},
    {'1': 'twilio_config', '3': 122, '4': 1, '5': 11, '6': '.rellm.TwilioConfig', '9': 6, '10': 'twilioConfig', '17': true},
    {'1': 'bird_config', '3': 123, '4': 1, '5': 11, '6': '.rellm.BirdConfig', '9': 7, '10': 'birdConfig', '17': true},
    {'1': 'stripe_config', '3': 124, '4': 1, '5': 11, '6': '.rellm.StripeConfig', '9': 8, '10': 'stripeConfig', '17': true},
    {'1': 'telnyx_config', '3': 125, '4': 1, '5': 11, '6': '.rellm.TelnyxConfig', '9': 9, '10': 'telnyxConfig', '17': true},
    {'1': 'stalwart_config', '3': 126, '4': 1, '5': 11, '6': '.rellm.StalwartConfig', '9': 10, '10': 'stalwartConfig', '17': true},
    {'1': 'custom_css_configuration', '3': 127, '4': 1, '5': 11, '6': '.rellm.CustomCSSConfiguration', '9': 11, '10': 'customCssConfiguration', '17': true},
    {'1': 'preferred_email_apis', '3': 128, '4': 3, '5': 14, '6': '.rellm.EmailVerificationAPI', '10': 'preferredEmailApis'},
    {'1': 'available_email_apis', '3': 129, '4': 3, '5': 14, '6': '.rellm.EmailVerificationAPI', '10': 'availableEmailApis'},
    {'1': 'postmark_config', '3': 131, '4': 1, '5': 11, '6': '.rellm.PostmarkConfig', '9': 12, '10': 'postmarkConfig', '17': true},
    {'1': 'sendgrid_config', '3': 132, '4': 1, '5': 11, '6': '.rellm.SendgridConfig', '9': 13, '10': 'sendgridConfig', '17': true},
    {'1': 'mailgun_config', '3': 133, '4': 1, '5': 11, '6': '.rellm.MailgunConfig', '9': 14, '10': 'mailgunConfig', '17': true},
    {'1': 'subdomain_settings', '3': 130, '4': 1, '5': 11, '6': '.rellm.SubdomainSettings', '9': 15, '10': 'subdomainSettings', '17': true},
  ],
  '8': [
    {'1': '_server_info'},
    {'1': '_federation_info'},
    {'1': '_custom_tabs'},
    {'1': '_external_cdn_config'},
    {'1': '_cluster_resources'},
    {'1': '_web_push_config'},
    {'1': '_twilio_config'},
    {'1': '_bird_config'},
    {'1': '_stripe_config'},
    {'1': '_telnyx_config'},
    {'1': '_stalwart_config'},
    {'1': '_custom_css_configuration'},
    {'1': '_postmark_config'},
    {'1': '_sendgrid_config'},
    {'1': '_mailgun_config'},
    {'1': '_subdomain_settings'},
  ],
};

/// Descriptor for `ServerConfiguration`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List serverConfigurationDescriptor = $convert.base64Decode(
    'ChNTZXJ2ZXJDb25maWd1cmF0aW9uEjcKC3NlcnZlcl9pbmZvGAEgASgLMhEucmVsbG0uU2Vydm'
    'VySW5mb0gAUgpzZXJ2ZXJJbmZviAEBEkMKD2ZlZGVyYXRpb25faW5mbxgCIAEoCzIVLnJlbGxt'
    'LkZlZGVyYXRpb25JbmZvSAFSDmZlZGVyYXRpb25JbmZviAEBEk8KGmFub255bW91c191c2VyX3'
    'Blcm1pc3Npb25zGAogAygOMhEucmVsbG0uUGVybWlzc2lvblIYYW5vbnltb3VzVXNlclBlcm1p'
    'c3Npb25zEksKGGRlZmF1bHRfdXNlcl9wZXJtaXNzaW9ucxgLIAMoDjIRLnJlbGxtLlBlcm1pc3'
    'Npb25SFmRlZmF1bHRVc2VyUGVybWlzc2lvbnMSRwoWYmFzaWNfdXNlcl9wZXJtaXNzaW9ucxgM'
    'IAMoDjIRLnJlbGxtLlBlcm1pc3Npb25SFGJhc2ljVXNlclBlcm1pc3Npb25zEkMKC2N1c3RvbV'
    '90YWJzGBMgASgLMh0ucmVsbG0uQ3VzdG9tTmF2aWdhdGlvblRhYlNldEgCUgpjdXN0b21UYWJz'
    'iAEBEj8KD3Blb3BsZV9zZXR0aW5ncxgUIAEoCzIWLnJlbGxtLkZlYXR1cmVTZXR0aW5nc1IOcG'
    'VvcGxlU2V0dGluZ3MSPQoOZ3JvdXBfc2V0dGluZ3MYFSABKAsyFi5yZWxsbS5GZWF0dXJlU2V0'
    'dGluZ3NSDWdyb3VwU2V0dGluZ3MSOAoNcG9zdF9zZXR0aW5ncxgWIAEoCzITLnJlbGxtLlBvc3'
    'RTZXR0aW5nc1IMcG9zdFNldHRpbmdzEjsKDmV2ZW50X3NldHRpbmdzGBcgASgLMhQucmVsbG0u'
    'RXZlbnRTZXR0aW5nc1INZXZlbnRTZXR0aW5ncxI7Cg5tZWRpYV9zZXR0aW5ncxgYIAEoCzIULn'
    'JlbGxtLk1lZGlhU2V0dGluZ3NSDW1lZGlhU2V0dGluZ3MSPgoPbWFya2V0X3NldHRpbmdzGBkg'
    'ASgLMhUucmVsbG0uTWFya2V0U2V0dGluZ3NSDm1hcmtldFNldHRpbmdzEj4KD3NlYXJjaF9zZX'
    'R0aW5ncxgcIAEoCzIVLnJlbGxtLlNlYXJjaFNldHRpbmdzUg5zZWFyY2hTZXR0aW5ncxJNChNl'
    'eHRlcm5hbF9jZG5fY29uZmlnGFogASgLMhgucmVsbG0uRXh0ZXJuYWxDRE5Db25maWdIA1IRZX'
    'h0ZXJuYWxDZG5Db25maWeIAQESSQoRY2x1c3Rlcl9yZXNvdXJjZXMYWyABKAsyFy5yZWxsbS5D'
    'bHVzdGVyUmVzb3VyY2VzSARSEGNsdXN0ZXJSZXNvdXJjZXOIAQESTgoVcHJpdmF0ZV91c2VyX3'
    'N0cmF0ZWd5GGQgASgOMhoucmVsbG0uUHJpdmF0ZVVzZXJTdHJhdGVneVITcHJpdmF0ZVVzZXJT'
    'dHJhdGVneRJVChdhdXRoZW50aWNhdGlvbl9mZWF0dXJlcxhlIAMoDjIcLnJlbGxtLkF1dGhlbn'
    'RpY2F0aW9uRmVhdHVyZVIWYXV0aGVudGljYXRpb25GZWF0dXJlcxJBCg93ZWJfcHVzaF9jb25m'
    'aWcYbiABKAsyFC5yZWxsbS5XZWJQdXNoQ29uZmlnSAVSDXdlYlB1c2hDb25maWeIAQESVgobc3'
    'VwcG9ydGVkX2NvbnRhY3RfcHJvdG9jb2xzGHcgAygOMhYucmVsbG0uQ29udGFjdFByb3RvY29s'
    'UhlzdXBwb3J0ZWRDb250YWN0UHJvdG9jb2xzEl0KG3ByZWZlcnJlZF92ZXJpZmljYXRpb25fYX'
    'Bpcxh4IAMoDjIdLnJlbGxtLkNvbnRhY3RWZXJpZmljYXRpb25BUElSGXByZWZlcnJlZFZlcmlm'
    'aWNhdGlvbkFwaXMSXQobYXZhaWxhYmxlX3ZlcmlmaWNhdGlvbl9hcGlzGHkgAygOMh0ucmVsbG'
    '0uQ29udGFjdFZlcmlmaWNhdGlvbkFQSVIZYXZhaWxhYmxlVmVyaWZpY2F0aW9uQXBpcxI9Cg10'
    'd2lsaW9fY29uZmlnGHogASgLMhMucmVsbG0uVHdpbGlvQ29uZmlnSAZSDHR3aWxpb0NvbmZpZ4'
    'gBARI3CgtiaXJkX2NvbmZpZxh7IAEoCzIRLnJlbGxtLkJpcmRDb25maWdIB1IKYmlyZENvbmZp'
    'Z4gBARI9Cg1zdHJpcGVfY29uZmlnGHwgASgLMhMucmVsbG0uU3RyaXBlQ29uZmlnSAhSDHN0cm'
    'lwZUNvbmZpZ4gBARI9Cg10ZWxueXhfY29uZmlnGH0gASgLMhMucmVsbG0uVGVsbnl4Q29uZmln'
    'SAlSDHRlbG55eENvbmZpZ4gBARJDCg9zdGFsd2FydF9jb25maWcYfiABKAsyFS5yZWxsbS5TdG'
    'Fsd2FydENvbmZpZ0gKUg5zdGFsd2FydENvbmZpZ4gBARJcChhjdXN0b21fY3NzX2NvbmZpZ3Vy'
    'YXRpb24YfyABKAsyHS5yZWxsbS5DdXN0b21DU1NDb25maWd1cmF0aW9uSAtSFmN1c3RvbUNzc0'
    'NvbmZpZ3VyYXRpb26IAQESTgoUcHJlZmVycmVkX2VtYWlsX2FwaXMYgAEgAygOMhsucmVsbG0u'
    'RW1haWxWZXJpZmljYXRpb25BUElSEnByZWZlcnJlZEVtYWlsQXBpcxJOChRhdmFpbGFibGVfZW'
    '1haWxfYXBpcxiBASADKA4yGy5yZWxsbS5FbWFpbFZlcmlmaWNhdGlvbkFQSVISYXZhaWxhYmxl'
    'RW1haWxBcGlzEkQKD3Bvc3RtYXJrX2NvbmZpZxiDASABKAsyFS5yZWxsbS5Qb3N0bWFya0Nvbm'
    'ZpZ0gMUg5wb3N0bWFya0NvbmZpZ4gBARJECg9zZW5kZ3JpZF9jb25maWcYhAEgASgLMhUucmVs'
    'bG0uU2VuZGdyaWRDb25maWdIDVIOc2VuZGdyaWRDb25maWeIAQESQQoObWFpbGd1bl9jb25maW'
    'cYhQEgASgLMhQucmVsbG0uTWFpbGd1bkNvbmZpZ0gOUg1tYWlsZ3VuQ29uZmlniAEBEk0KEnN1'
    'YmRvbWFpbl9zZXR0aW5ncxiCASABKAsyGC5yZWxsbS5TdWJkb21haW5TZXR0aW5nc0gPUhFzdW'
    'Jkb21haW5TZXR0aW5nc4gBAUIOCgxfc2VydmVyX2luZm9CEgoQX2ZlZGVyYXRpb25faW5mb0IO'
    'CgxfY3VzdG9tX3RhYnNCFgoUX2V4dGVybmFsX2Nkbl9jb25maWdCFAoSX2NsdXN0ZXJfcmVzb3'
    'VyY2VzQhIKEF93ZWJfcHVzaF9jb25maWdCEAoOX3R3aWxpb19jb25maWdCDgoMX2JpcmRfY29u'
    'ZmlnQhAKDl9zdHJpcGVfY29uZmlnQhAKDl90ZWxueXhfY29uZmlnQhIKEF9zdGFsd2FydF9jb2'
    '5maWdCGwoZX2N1c3RvbV9jc3NfY29uZmlndXJhdGlvbkISChBfcG9zdG1hcmtfY29uZmlnQhIK'
    'EF9zZW5kZ3JpZF9jb25maWdCEQoPX21haWxndW5fY29uZmlnQhUKE19zdWJkb21haW5fc2V0dG'
    'luZ3M=');

@$core.Deprecated('Use subdomainSettingsDescriptor instead')
const SubdomainSettings$json = {
  '1': 'SubdomainSettings',
  '2': [
    {'1': 'subdomain_of', '3': 1, '4': 1, '5': 9, '10': 'subdomainOf'},
    {'1': 'subdomain', '3': 2, '4': 1, '5': 9, '10': 'subdomain'},
    {'1': 'share_content_from_followers', '3': 3, '4': 1, '5': 8, '10': 'shareContentFromFollowers'},
    {'1': 'share_content_from_following', '3': 4, '4': 1, '5': 8, '10': 'shareContentFromFollowing'},
    {'1': 'share_content_from_friends', '3': 5, '4': 1, '5': 8, '10': 'shareContentFromFriends'},
    {'1': 'custom_css_configuration', '3': 6, '4': 1, '5': 11, '6': '.rellm.CustomCSSConfiguration', '9': 0, '10': 'customCssConfiguration', '17': true},
    {'1': 'custom_frontend_host', '3': 7, '4': 1, '5': 9, '9': 1, '10': 'customFrontendHost', '17': true},
    {'1': 'site_name', '3': 8, '4': 1, '5': 9, '9': 2, '10': 'siteName', '17': true},
    {'1': 'site_short_name', '3': 9, '4': 1, '5': 9, '9': 3, '10': 'siteShortName', '17': true},
    {'1': 'site_description', '3': 10, '4': 1, '5': 9, '9': 4, '10': 'siteDescription', '17': true},
    {'1': 'custom_tabs', '3': 11, '4': 1, '5': 11, '6': '.rellm.CustomNavigationTabSet', '9': 5, '10': 'customTabs', '17': true},
    {'1': 'site_logo', '3': 12, '4': 1, '5': 11, '6': '.rellm.ServerLogo', '9': 6, '10': 'siteLogo', '17': true},
    {'1': 'site_colors', '3': 13, '4': 1, '5': 11, '6': '.rellm.ServerColors', '9': 7, '10': 'siteColors', '17': true},
    {'1': 'site_privacy_policy', '3': 14, '4': 1, '5': 9, '9': 8, '10': 'sitePrivacyPolicy', '17': true},
    {'1': 'site_media_policy', '3': 15, '4': 1, '5': 9, '9': 9, '10': 'siteMediaPolicy', '17': true},
    {'1': 'disable_countabilibar', '3': 16, '4': 1, '5': 8, '9': 10, '10': 'disableCountabilibar', '17': true},
    {'1': 'custom_frontend_host_verified', '3': 17, '4': 1, '5': 8, '9': 11, '10': 'customFrontendHostVerified', '17': true},
    {'1': 'custom_frontend_host_challenge', '3': 18, '4': 1, '5': 9, '9': 12, '10': 'customFrontendHostChallenge', '17': true},
  ],
  '8': [
    {'1': '_custom_css_configuration'},
    {'1': '_custom_frontend_host'},
    {'1': '_site_name'},
    {'1': '_site_short_name'},
    {'1': '_site_description'},
    {'1': '_custom_tabs'},
    {'1': '_site_logo'},
    {'1': '_site_colors'},
    {'1': '_site_privacy_policy'},
    {'1': '_site_media_policy'},
    {'1': '_disable_countabilibar'},
    {'1': '_custom_frontend_host_verified'},
    {'1': '_custom_frontend_host_challenge'},
  ],
};

/// Descriptor for `SubdomainSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List subdomainSettingsDescriptor = $convert.base64Decode(
    'ChFTdWJkb21haW5TZXR0aW5ncxIhCgxzdWJkb21haW5fb2YYASABKAlSC3N1YmRvbWFpbk9mEh'
    'wKCXN1YmRvbWFpbhgCIAEoCVIJc3ViZG9tYWluEj8KHHNoYXJlX2NvbnRlbnRfZnJvbV9mb2xs'
    'b3dlcnMYAyABKAhSGXNoYXJlQ29udGVudEZyb21Gb2xsb3dlcnMSPwocc2hhcmVfY29udGVudF'
    '9mcm9tX2ZvbGxvd2luZxgEIAEoCFIZc2hhcmVDb250ZW50RnJvbUZvbGxvd2luZxI7ChpzaGFy'
    'ZV9jb250ZW50X2Zyb21fZnJpZW5kcxgFIAEoCFIXc2hhcmVDb250ZW50RnJvbUZyaWVuZHMSXA'
    'oYY3VzdG9tX2Nzc19jb25maWd1cmF0aW9uGAYgASgLMh0ucmVsbG0uQ3VzdG9tQ1NTQ29uZmln'
    'dXJhdGlvbkgAUhZjdXN0b21Dc3NDb25maWd1cmF0aW9uiAEBEjUKFGN1c3RvbV9mcm9udGVuZF'
    '9ob3N0GAcgASgJSAFSEmN1c3RvbUZyb250ZW5kSG9zdIgBARIgCglzaXRlX25hbWUYCCABKAlI'
    'AlIIc2l0ZU5hbWWIAQESKwoPc2l0ZV9zaG9ydF9uYW1lGAkgASgJSANSDXNpdGVTaG9ydE5hbW'
    'WIAQESLgoQc2l0ZV9kZXNjcmlwdGlvbhgKIAEoCUgEUg9zaXRlRGVzY3JpcHRpb26IAQESQwoL'
    'Y3VzdG9tX3RhYnMYCyABKAsyHS5yZWxsbS5DdXN0b21OYXZpZ2F0aW9uVGFiU2V0SAVSCmN1c3'
    'RvbVRhYnOIAQESMwoJc2l0ZV9sb2dvGAwgASgLMhEucmVsbG0uU2VydmVyTG9nb0gGUghzaXRl'
    'TG9nb4gBARI5CgtzaXRlX2NvbG9ycxgNIAEoCzITLnJlbGxtLlNlcnZlckNvbG9yc0gHUgpzaX'
    'RlQ29sb3JziAEBEjMKE3NpdGVfcHJpdmFjeV9wb2xpY3kYDiABKAlICFIRc2l0ZVByaXZhY3lQ'
    'b2xpY3mIAQESLwoRc2l0ZV9tZWRpYV9wb2xpY3kYDyABKAlICVIPc2l0ZU1lZGlhUG9saWN5iA'
    'EBEjgKFWRpc2FibGVfY291bnRhYmlsaWJhchgQIAEoCEgKUhRkaXNhYmxlQ291bnRhYmlsaWJh'
    'cogBARJGCh1jdXN0b21fZnJvbnRlbmRfaG9zdF92ZXJpZmllZBgRIAEoCEgLUhpjdXN0b21Gcm'
    '9udGVuZEhvc3RWZXJpZmllZIgBARJICh5jdXN0b21fZnJvbnRlbmRfaG9zdF9jaGFsbGVuZ2UY'
    'EiABKAlIDFIbY3VzdG9tRnJvbnRlbmRIb3N0Q2hhbGxlbmdliAEBQhsKGV9jdXN0b21fY3NzX2'
    'NvbmZpZ3VyYXRpb25CFwoVX2N1c3RvbV9mcm9udGVuZF9ob3N0QgwKCl9zaXRlX25hbWVCEgoQ'
    'X3NpdGVfc2hvcnRfbmFtZUITChFfc2l0ZV9kZXNjcmlwdGlvbkIOCgxfY3VzdG9tX3RhYnNCDA'
    'oKX3NpdGVfbG9nb0IOCgxfc2l0ZV9jb2xvcnNCFgoUX3NpdGVfcHJpdmFjeV9wb2xpY3lCFAoS'
    'X3NpdGVfbWVkaWFfcG9saWN5QhgKFl9kaXNhYmxlX2NvdW50YWJpbGliYXJCIAoeX2N1c3RvbV'
    '9mcm9udGVuZF9ob3N0X3ZlcmlmaWVkQiEKH19jdXN0b21fZnJvbnRlbmRfaG9zdF9jaGFsbGVu'
    'Z2U=');

@$core.Deprecated('Use clusterResourcesDescriptor instead')
const ClusterResources$json = {
  '1': 'ClusterResources',
  '2': [
    {'1': 'namespace_id', '3': 1, '4': 1, '5': 9, '10': 'namespaceId'},
    {'1': 'conductor_host', '3': 2, '4': 1, '5': 9, '10': 'conductorHost'},
    {'1': 'cluster_shared_secret', '3': 3, '4': 1, '5': 9, '10': 'clusterSharedSecret'},
    {'1': 'conductor_state', '3': 4, '4': 1, '5': 11, '6': '.rellm.ClusterConductorState', '9': 0, '10': 'conductorState', '17': true},
  ],
  '8': [
    {'1': '_conductor_state'},
  ],
};

/// Descriptor for `ClusterResources`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clusterResourcesDescriptor = $convert.base64Decode(
    'ChBDbHVzdGVyUmVzb3VyY2VzEiEKDG5hbWVzcGFjZV9pZBgBIAEoCVILbmFtZXNwYWNlSWQSJQ'
    'oOY29uZHVjdG9yX2hvc3QYAiABKAlSDWNvbmR1Y3Rvckhvc3QSMgoVY2x1c3Rlcl9zaGFyZWRf'
    'c2VjcmV0GAMgASgJUhNjbHVzdGVyU2hhcmVkU2VjcmV0EkoKD2NvbmR1Y3Rvcl9zdGF0ZRgEIA'
    'EoCzIcLnJlbGxtLkNsdXN0ZXJDb25kdWN0b3JTdGF0ZUgAUg5jb25kdWN0b3JTdGF0ZYgBAUIS'
    'ChBfY29uZHVjdG9yX3N0YXRl');

@$core.Deprecated('Use clusterConductorStateDescriptor instead')
const ClusterConductorState$json = {
  '1': 'ClusterConductorState',
  '2': [
    {'1': 'locks', '3': 1, '4': 3, '5': 11, '6': '.rellm.ClusterResourceLock', '10': 'locks'},
    {'1': 'limits', '3': 2, '4': 3, '5': 11, '6': '.rellm.ClusterResourceLimit', '10': 'limits'},
  ],
};

/// Descriptor for `ClusterConductorState`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clusterConductorStateDescriptor = $convert.base64Decode(
    'ChVDbHVzdGVyQ29uZHVjdG9yU3RhdGUSMAoFbG9ja3MYASADKAsyGi5yZWxsbS5DbHVzdGVyUm'
    'Vzb3VyY2VMb2NrUgVsb2NrcxIzCgZsaW1pdHMYAiADKAsyGy5yZWxsbS5DbHVzdGVyUmVzb3Vy'
    'Y2VMaW1pdFIGbGltaXRz');

@$core.Deprecated('Use clusterResourceLockDescriptor instead')
const ClusterResourceLock$json = {
  '1': 'ClusterResourceLock',
  '2': [
    {'1': 'lock_holder_namespace_id', '3': 1, '4': 1, '5': 9, '10': 'lockHolderNamespaceId'},
    {'1': 'resources', '3': 2, '4': 3, '5': 14, '6': '.rellm.ClusterResource', '10': 'resources'},
    {'1': 'acquired_at', '3': 20, '4': 1, '5': 11, '6': '.google.protobuf.Timestamp', '10': 'acquiredAt'},
  ],
};

/// Descriptor for `ClusterResourceLock`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clusterResourceLockDescriptor = $convert.base64Decode(
    'ChNDbHVzdGVyUmVzb3VyY2VMb2NrEjcKGGxvY2tfaG9sZGVyX25hbWVzcGFjZV9pZBgBIAEoCV'
    'IVbG9ja0hvbGRlck5hbWVzcGFjZUlkEjQKCXJlc291cmNlcxgCIAMoDjIWLnJlbGxtLkNsdXN0'
    'ZXJSZXNvdXJjZVIJcmVzb3VyY2VzEjsKC2FjcXVpcmVkX2F0GBQgASgLMhouZ29vZ2xlLnByb3'
    'RvYnVmLlRpbWVzdGFtcFIKYWNxdWlyZWRBdA==');

@$core.Deprecated('Use clusterResourceLimitDescriptor instead')
const ClusterResourceLimit$json = {
  '1': 'ClusterResourceLimit',
  '2': [
    {'1': 'resource', '3': 1, '4': 3, '5': 14, '6': '.rellm.ClusterResource', '10': 'resource'},
    {'1': 'limit', '3': 2, '4': 3, '5': 13, '10': 'limit'},
  ],
};

/// Descriptor for `ClusterResourceLimit`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List clusterResourceLimitDescriptor = $convert.base64Decode(
    'ChRDbHVzdGVyUmVzb3VyY2VMaW1pdBIyCghyZXNvdXJjZRgBIAMoDjIWLnJlbGxtLkNsdXN0ZX'
    'JSZXNvdXJjZVIIcmVzb3VyY2USFAoFbGltaXQYAiADKA1SBWxpbWl0');

@$core.Deprecated('Use lockClusterResourcesRequestDescriptor instead')
const LockClusterResourcesRequest$json = {
  '1': 'LockClusterResourcesRequest',
  '2': [
    {'1': 'namespace_id', '3': 1, '4': 1, '5': 9, '10': 'namespaceId'},
    {'1': 'resources', '3': 2, '4': 3, '5': 14, '6': '.rellm.ClusterResource', '10': 'resources'},
  ],
};

/// Descriptor for `LockClusterResourcesRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lockClusterResourcesRequestDescriptor = $convert.base64Decode(
    'ChtMb2NrQ2x1c3RlclJlc291cmNlc1JlcXVlc3QSIQoMbmFtZXNwYWNlX2lkGAEgASgJUgtuYW'
    '1lc3BhY2VJZBI0CglyZXNvdXJjZXMYAiADKA4yFi5yZWxsbS5DbHVzdGVyUmVzb3VyY2VSCXJl'
    'c291cmNlcw==');

@$core.Deprecated('Use lockClusterResourcesResponseDescriptor instead')
const LockClusterResourcesResponse$json = {
  '1': 'LockClusterResourcesResponse',
  '2': [
    {'1': 'granted', '3': 1, '4': 1, '5': 8, '10': 'granted'},
    {'1': 'holder', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'holder', '17': true},
  ],
  '8': [
    {'1': '_holder'},
  ],
};

/// Descriptor for `LockClusterResourcesResponse`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List lockClusterResourcesResponseDescriptor = $convert.base64Decode(
    'ChxMb2NrQ2x1c3RlclJlc291cmNlc1Jlc3BvbnNlEhgKB2dyYW50ZWQYASABKAhSB2dyYW50ZW'
    'QSGwoGaG9sZGVyGAIgASgJSABSBmhvbGRlcogBAUIJCgdfaG9sZGVy');

@$core.Deprecated('Use freeClusterResourcesRequestDescriptor instead')
const FreeClusterResourcesRequest$json = {
  '1': 'FreeClusterResourcesRequest',
  '2': [
    {'1': 'namespace_id', '3': 1, '4': 1, '5': 9, '10': 'namespaceId'},
    {'1': 'resources', '3': 2, '4': 3, '5': 14, '6': '.rellm.ClusterResource', '10': 'resources'},
  ],
};

/// Descriptor for `FreeClusterResourcesRequest`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List freeClusterResourcesRequestDescriptor = $convert.base64Decode(
    'ChtGcmVlQ2x1c3RlclJlc291cmNlc1JlcXVlc3QSIQoMbmFtZXNwYWNlX2lkGAEgASgJUgtuYW'
    '1lc3BhY2VJZBI0CglyZXNvdXJjZXMYAiADKA4yFi5yZWxsbS5DbHVzdGVyUmVzb3VyY2VSCXJl'
    'c291cmNlcw==');

@$core.Deprecated('Use externalCDNConfigDescriptor instead')
const ExternalCDNConfig$json = {
  '1': 'ExternalCDNConfig',
  '2': [
    {'1': 'frontend_host', '3': 1, '4': 1, '5': 9, '10': 'frontendHost'},
    {'1': 'backend_host', '3': 2, '4': 1, '5': 9, '10': 'backendHost'},
    {'1': 'secure_media', '3': 3, '4': 1, '5': 8, '10': 'secureMedia'},
    {'1': 'media_ipv4_allowlist', '3': 4, '4': 1, '5': 9, '9': 0, '10': 'mediaIpv4Allowlist', '17': true},
    {'1': 'media_ipv6_allowlist', '3': 5, '4': 1, '5': 9, '9': 1, '10': 'mediaIpv6Allowlist', '17': true},
    {'1': 'cdn_grpc', '3': 6, '4': 1, '5': 8, '10': 'cdnGrpc'},
  ],
  '8': [
    {'1': '_media_ipv4_allowlist'},
    {'1': '_media_ipv6_allowlist'},
  ],
};

/// Descriptor for `ExternalCDNConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List externalCDNConfigDescriptor = $convert.base64Decode(
    'ChFFeHRlcm5hbENETkNvbmZpZxIjCg1mcm9udGVuZF9ob3N0GAEgASgJUgxmcm9udGVuZEhvc3'
    'QSIQoMYmFja2VuZF9ob3N0GAIgASgJUgtiYWNrZW5kSG9zdBIhCgxzZWN1cmVfbWVkaWEYAyAB'
    'KAhSC3NlY3VyZU1lZGlhEjUKFG1lZGlhX2lwdjRfYWxsb3dsaXN0GAQgASgJSABSEm1lZGlhSX'
    'B2NEFsbG93bGlzdIgBARI1ChRtZWRpYV9pcHY2X2FsbG93bGlzdBgFIAEoCUgBUhJtZWRpYUlw'
    'djZBbGxvd2xpc3SIAQESGQoIY2RuX2dycGMYBiABKAhSB2NkbkdycGNCFwoVX21lZGlhX2lwdj'
    'RfYWxsb3dsaXN0QhcKFV9tZWRpYV9pcHY2X2FsbG93bGlzdA==');

@$core.Deprecated('Use mediaSettingsDescriptor instead')
const MediaSettings$json = {
  '1': 'MediaSettings',
  '2': [
    {'1': 'visible', '3': 1, '4': 1, '5': 8, '10': 'visible'},
    {'1': 'default_moderation', '3': 2, '4': 1, '5': 14, '6': '.rellm.Moderation', '10': 'defaultModeration'},
    {'1': 'default_visibility', '3': 3, '4': 1, '5': 14, '6': '.rellm.Visibility', '10': 'defaultVisibility'},
    {'1': 'default_user_media_allocation_bytes', '3': 4, '4': 1, '5': 4, '10': 'defaultUserMediaAllocationBytes'},
    {'1': 'block_cors_anonymous_media_access', '3': 20, '4': 1, '5': 8, '10': 'blockCorsAnonymousMediaAccess'},
    {'1': 'licensed_media_visible_globally', '3': 21, '4': 1, '5': 8, '10': 'licensedMediaVisibleGlobally'},
    {'1': 'hls_streaming_enabled', '3': 22, '4': 1, '5': 8, '10': 'hlsStreamingEnabled'},
    {'1': 'server_media_allocation_bytes', '3': 5, '4': 1, '5': 4, '10': 'serverMediaAllocationBytes'},
    {'1': 'server_media_usage_bytes', '3': 6, '4': 1, '5': 4, '10': 'serverMediaUsageBytes'},
    {'1': 'server_media_usage_calculated_at', '3': 7, '4': 1, '5': 11, '6': '.google.protobuf.Timestamp', '10': 'serverMediaUsageCalculatedAt'},
    {'1': 'server_object_storage_usage_bytes', '3': 8, '4': 1, '5': 4, '10': 'serverObjectStorageUsageBytes'},
    {'1': 'server_object_storage_usage_calculated_at', '3': 9, '4': 1, '5': 11, '6': '.google.protobuf.Timestamp', '10': 'serverObjectStorageUsageCalculatedAt'},
    {'1': 'disable_link_preview_images', '3': 10, '4': 1, '5': 8, '10': 'disableLinkPreviewImages'},
    {'1': 'prefer_metadata_for_link_preview_images', '3': 11, '4': 1, '5': 8, '10': 'preferMetadataForLinkPreviewImages'},
  ],
};

/// Descriptor for `MediaSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List mediaSettingsDescriptor = $convert.base64Decode(
    'Cg1NZWRpYVNldHRpbmdzEhgKB3Zpc2libGUYASABKAhSB3Zpc2libGUSQAoSZGVmYXVsdF9tb2'
    'RlcmF0aW9uGAIgASgOMhEucmVsbG0uTW9kZXJhdGlvblIRZGVmYXVsdE1vZGVyYXRpb24SQAoS'
    'ZGVmYXVsdF92aXNpYmlsaXR5GAMgASgOMhEucmVsbG0uVmlzaWJpbGl0eVIRZGVmYXVsdFZpc2'
    'liaWxpdHkSTAojZGVmYXVsdF91c2VyX21lZGlhX2FsbG9jYXRpb25fYnl0ZXMYBCABKARSH2Rl'
    'ZmF1bHRVc2VyTWVkaWFBbGxvY2F0aW9uQnl0ZXMSSAohYmxvY2tfY29yc19hbm9ueW1vdXNfbW'
    'VkaWFfYWNjZXNzGBQgASgIUh1ibG9ja0NvcnNBbm9ueW1vdXNNZWRpYUFjY2VzcxJFCh9saWNl'
    'bnNlZF9tZWRpYV92aXNpYmxlX2dsb2JhbGx5GBUgASgIUhxsaWNlbnNlZE1lZGlhVmlzaWJsZU'
    'dsb2JhbGx5EjIKFWhsc19zdHJlYW1pbmdfZW5hYmxlZBgWIAEoCFITaGxzU3RyZWFtaW5nRW5h'
    'YmxlZBJBCh1zZXJ2ZXJfbWVkaWFfYWxsb2NhdGlvbl9ieXRlcxgFIAEoBFIac2VydmVyTWVkaW'
    'FBbGxvY2F0aW9uQnl0ZXMSNwoYc2VydmVyX21lZGlhX3VzYWdlX2J5dGVzGAYgASgEUhVzZXJ2'
    'ZXJNZWRpYVVzYWdlQnl0ZXMSYgogc2VydmVyX21lZGlhX3VzYWdlX2NhbGN1bGF0ZWRfYXQYBy'
    'ABKAsyGi5nb29nbGUucHJvdG9idWYuVGltZXN0YW1wUhxzZXJ2ZXJNZWRpYVVzYWdlQ2FsY3Vs'
    'YXRlZEF0EkgKIXNlcnZlcl9vYmplY3Rfc3RvcmFnZV91c2FnZV9ieXRlcxgIIAEoBFIdc2Vydm'
    'VyT2JqZWN0U3RvcmFnZVVzYWdlQnl0ZXMScwopc2VydmVyX29iamVjdF9zdG9yYWdlX3VzYWdl'
    'X2NhbGN1bGF0ZWRfYXQYCSABKAsyGi5nb29nbGUucHJvdG9idWYuVGltZXN0YW1wUiRzZXJ2ZX'
    'JPYmplY3RTdG9yYWdlVXNhZ2VDYWxjdWxhdGVkQXQSPQobZGlzYWJsZV9saW5rX3ByZXZpZXdf'
    'aW1hZ2VzGAogASgIUhhkaXNhYmxlTGlua1ByZXZpZXdJbWFnZXMSUwoncHJlZmVyX21ldGFkYX'
    'RhX2Zvcl9saW5rX3ByZXZpZXdfaW1hZ2VzGAsgASgIUiJwcmVmZXJNZXRhZGF0YUZvckxpbmtQ'
    'cmV2aWV3SW1hZ2Vz');

@$core.Deprecated('Use marketSettingsDescriptor instead')
const MarketSettings$json = {
  '1': 'MarketSettings',
  '2': [
    {'1': 'enabled', '3': 1, '4': 1, '5': 8, '10': 'enabled'},
    {'1': 'stripe_configured', '3': 2, '4': 1, '5': 8, '10': 'stripeConfigured'},
  ],
};

/// Descriptor for `MarketSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List marketSettingsDescriptor = $convert.base64Decode(
    'Cg5NYXJrZXRTZXR0aW5ncxIYCgdlbmFibGVkGAEgASgIUgdlbmFibGVkEisKEXN0cmlwZV9jb2'
    '5maWd1cmVkGAIgASgIUhBzdHJpcGVDb25maWd1cmVk');

@$core.Deprecated('Use searchSettingsDescriptor instead')
const SearchSettings$json = {
  '1': 'SearchSettings',
  '2': [
    {'1': 'semantic_search_enabled', '3': 1, '4': 1, '5': 8, '10': 'semanticSearchEnabled'},
    {'1': 'embedding_model', '3': 2, '4': 1, '5': 9, '10': 'embeddingModel'},
    {'1': 'available_models', '3': 3, '4': 3, '5': 11, '6': '.rellm.EmbeddingModel', '10': 'availableModels'},
    {'1': 'model_chosen_by_cluster', '3': 4, '4': 1, '5': 8, '10': 'modelChosenByCluster'},
    {'1': 'embedding_service_available', '3': 5, '4': 1, '5': 8, '10': 'embeddingServiceAvailable'},
  ],
};

/// Descriptor for `SearchSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List searchSettingsDescriptor = $convert.base64Decode(
    'Cg5TZWFyY2hTZXR0aW5ncxI2ChdzZW1hbnRpY19zZWFyY2hfZW5hYmxlZBgBIAEoCFIVc2VtYW'
    '50aWNTZWFyY2hFbmFibGVkEicKD2VtYmVkZGluZ19tb2RlbBgCIAEoCVIOZW1iZWRkaW5nTW9k'
    'ZWwSQAoQYXZhaWxhYmxlX21vZGVscxgDIAMoCzIVLnJlbGxtLkVtYmVkZGluZ01vZGVsUg9hdm'
    'FpbGFibGVNb2RlbHMSNQoXbW9kZWxfY2hvc2VuX2J5X2NsdXN0ZXIYBCABKAhSFG1vZGVsQ2hv'
    'c2VuQnlDbHVzdGVyEj4KG2VtYmVkZGluZ19zZXJ2aWNlX2F2YWlsYWJsZRgFIAEoCFIZZW1iZW'
    'RkaW5nU2VydmljZUF2YWlsYWJsZQ==');

@$core.Deprecated('Use embeddingModelDescriptor instead')
const EmbeddingModel$json = {
  '1': 'EmbeddingModel',
  '2': [
    {'1': 'id', '3': 1, '4': 1, '5': 9, '10': 'id'},
    {'1': 'name', '3': 2, '4': 1, '5': 9, '10': 'name'},
    {'1': 'description', '3': 3, '4': 1, '5': 9, '10': 'description'},
    {'1': 'dimensions', '3': 4, '4': 1, '5': 13, '10': 'dimensions'},
    {'1': 'download_megabytes', '3': 5, '4': 1, '5': 13, '10': 'downloadMegabytes'},
    {'1': 'multilingual', '3': 6, '4': 1, '5': 8, '10': 'multilingual'},
    {'1': 'memory_megabytes', '3': 7, '4': 1, '5': 13, '10': 'memoryMegabytes'},
  ],
};

/// Descriptor for `EmbeddingModel`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List embeddingModelDescriptor = $convert.base64Decode(
    'Cg5FbWJlZGRpbmdNb2RlbBIOCgJpZBgBIAEoCVICaWQSEgoEbmFtZRgCIAEoCVIEbmFtZRIgCg'
    'tkZXNjcmlwdGlvbhgDIAEoCVILZGVzY3JpcHRpb24SHgoKZGltZW5zaW9ucxgEIAEoDVIKZGlt'
    'ZW5zaW9ucxItChJkb3dubG9hZF9tZWdhYnl0ZXMYBSABKA1SEWRvd25sb2FkTWVnYWJ5dGVzEi'
    'IKDG11bHRpbGluZ3VhbBgGIAEoCFIMbXVsdGlsaW5ndWFsEikKEG1lbW9yeV9tZWdhYnl0ZXMY'
    'ByABKA1SD21lbW9yeU1lZ2FieXRlcw==');

@$core.Deprecated('Use featureSettingsDescriptor instead')
const FeatureSettings$json = {
  '1': 'FeatureSettings',
  '2': [
    {'1': 'visible', '3': 1, '4': 1, '5': 8, '10': 'visible'},
    {'1': 'default_moderation', '3': 2, '4': 1, '5': 14, '6': '.rellm.Moderation', '10': 'defaultModeration'},
    {'1': 'default_visibility', '3': 3, '4': 1, '5': 14, '6': '.rellm.Visibility', '10': 'defaultVisibility'},
    {'1': 'alias_singular', '3': 4, '4': 1, '5': 9, '9': 0, '10': 'aliasSingular', '17': true},
    {'1': 'alias_plural', '3': 5, '4': 1, '5': 9, '9': 1, '10': 'aliasPlural', '17': true},
  ],
  '8': [
    {'1': '_alias_singular'},
    {'1': '_alias_plural'},
  ],
};

/// Descriptor for `FeatureSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List featureSettingsDescriptor = $convert.base64Decode(
    'Cg9GZWF0dXJlU2V0dGluZ3MSGAoHdmlzaWJsZRgBIAEoCFIHdmlzaWJsZRJAChJkZWZhdWx0X2'
    '1vZGVyYXRpb24YAiABKA4yES5yZWxsbS5Nb2RlcmF0aW9uUhFkZWZhdWx0TW9kZXJhdGlvbhJA'
    'ChJkZWZhdWx0X3Zpc2liaWxpdHkYAyABKA4yES5yZWxsbS5WaXNpYmlsaXR5UhFkZWZhdWx0Vm'
    'lzaWJpbGl0eRIqCg5hbGlhc19zaW5ndWxhchgEIAEoCUgAUg1hbGlhc1Npbmd1bGFyiAEBEiYK'
    'DGFsaWFzX3BsdXJhbBgFIAEoCUgBUgthbGlhc1BsdXJhbIgBAUIRCg9fYWxpYXNfc2luZ3VsYX'
    'JCDwoNX2FsaWFzX3BsdXJhbA==');

@$core.Deprecated('Use postSettingsDescriptor instead')
const PostSettings$json = {
  '1': 'PostSettings',
  '2': [
    {'1': 'visible', '3': 1, '4': 1, '5': 8, '10': 'visible'},
    {'1': 'default_moderation', '3': 2, '4': 1, '5': 14, '6': '.rellm.Moderation', '10': 'defaultModeration'},
    {'1': 'default_visibility', '3': 3, '4': 1, '5': 14, '6': '.rellm.Visibility', '10': 'defaultVisibility'},
    {'1': 'alias_singular', '3': 4, '4': 1, '5': 9, '9': 0, '10': 'aliasSingular', '17': true},
    {'1': 'alias_plural', '3': 5, '4': 1, '5': 9, '9': 1, '10': 'aliasPlural', '17': true},
    {'1': 'enable_replies', '3': 6, '4': 1, '5': 8, '9': 2, '10': 'enableReplies', '17': true},
    {'1': 'default_sort', '3': 7, '4': 1, '5': 14, '6': '.rellm.DefaultPostsSort', '10': 'defaultSort'},
  ],
  '8': [
    {'1': '_alias_singular'},
    {'1': '_alias_plural'},
    {'1': '_enable_replies'},
  ],
};

/// Descriptor for `PostSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List postSettingsDescriptor = $convert.base64Decode(
    'CgxQb3N0U2V0dGluZ3MSGAoHdmlzaWJsZRgBIAEoCFIHdmlzaWJsZRJAChJkZWZhdWx0X21vZG'
    'VyYXRpb24YAiABKA4yES5yZWxsbS5Nb2RlcmF0aW9uUhFkZWZhdWx0TW9kZXJhdGlvbhJAChJk'
    'ZWZhdWx0X3Zpc2liaWxpdHkYAyABKA4yES5yZWxsbS5WaXNpYmlsaXR5UhFkZWZhdWx0VmlzaW'
    'JpbGl0eRIqCg5hbGlhc19zaW5ndWxhchgEIAEoCUgAUg1hbGlhc1Npbmd1bGFyiAEBEiYKDGFs'
    'aWFzX3BsdXJhbBgFIAEoCUgBUgthbGlhc1BsdXJhbIgBARIqCg5lbmFibGVfcmVwbGllcxgGIA'
    'EoCEgCUg1lbmFibGVSZXBsaWVziAEBEjoKDGRlZmF1bHRfc29ydBgHIAEoDjIXLnJlbGxtLkRl'
    'ZmF1bHRQb3N0c1NvcnRSC2RlZmF1bHRTb3J0QhEKD19hbGlhc19zaW5ndWxhckIPCg1fYWxpYX'
    'NfcGx1cmFsQhEKD19lbmFibGVfcmVwbGllcw==');

@$core.Deprecated('Use eventSettingsDescriptor instead')
const EventSettings$json = {
  '1': 'EventSettings',
  '2': [
    {'1': 'visible', '3': 1, '4': 1, '5': 8, '10': 'visible'},
    {'1': 'default_moderation', '3': 2, '4': 1, '5': 14, '6': '.rellm.Moderation', '10': 'defaultModeration'},
    {'1': 'default_visibility', '3': 3, '4': 1, '5': 14, '6': '.rellm.Visibility', '10': 'defaultVisibility'},
    {'1': 'alias_singular', '3': 4, '4': 1, '5': 9, '9': 0, '10': 'aliasSingular', '17': true},
    {'1': 'alias_plural', '3': 5, '4': 1, '5': 9, '9': 1, '10': 'aliasPlural', '17': true},
    {'1': 'enable_replies', '3': 6, '4': 1, '5': 8, '9': 2, '10': 'enableReplies', '17': true},
    {'1': 'calendar_lookback_days', '3': 7, '4': 1, '5': 13, '9': 3, '10': 'calendarLookbackDays', '17': true},
    {'1': 'default_calendar_display_mode', '3': 8, '4': 1, '5': 14, '6': '.rellm.CalendarDisplayMode', '10': 'defaultCalendarDisplayMode'},
    {'1': 'show_started_or_long_events_by_default', '3': 9, '4': 1, '5': 8, '10': 'showStartedOrLongEventsByDefault'},
  ],
  '8': [
    {'1': '_alias_singular'},
    {'1': '_alias_plural'},
    {'1': '_enable_replies'},
    {'1': '_calendar_lookback_days'},
  ],
};

/// Descriptor for `EventSettings`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List eventSettingsDescriptor = $convert.base64Decode(
    'Cg1FdmVudFNldHRpbmdzEhgKB3Zpc2libGUYASABKAhSB3Zpc2libGUSQAoSZGVmYXVsdF9tb2'
    'RlcmF0aW9uGAIgASgOMhEucmVsbG0uTW9kZXJhdGlvblIRZGVmYXVsdE1vZGVyYXRpb24SQAoS'
    'ZGVmYXVsdF92aXNpYmlsaXR5GAMgASgOMhEucmVsbG0uVmlzaWJpbGl0eVIRZGVmYXVsdFZpc2'
    'liaWxpdHkSKgoOYWxpYXNfc2luZ3VsYXIYBCABKAlIAFINYWxpYXNTaW5ndWxhcogBARImCgxh'
    'bGlhc19wbHVyYWwYBSABKAlIAVILYWxpYXNQbHVyYWyIAQESKgoOZW5hYmxlX3JlcGxpZXMYBi'
    'ABKAhIAlINZW5hYmxlUmVwbGllc4gBARI5ChZjYWxlbmRhcl9sb29rYmFja19kYXlzGAcgASgN'
    'SANSFGNhbGVuZGFyTG9va2JhY2tEYXlziAEBEl0KHWRlZmF1bHRfY2FsZW5kYXJfZGlzcGxheV'
    '9tb2RlGAggASgOMhoucmVsbG0uQ2FsZW5kYXJEaXNwbGF5TW9kZVIaZGVmYXVsdENhbGVuZGFy'
    'RGlzcGxheU1vZGUSUAomc2hvd19zdGFydGVkX29yX2xvbmdfZXZlbnRzX2J5X2RlZmF1bHQYCS'
    'ABKAhSIHNob3dTdGFydGVkT3JMb25nRXZlbnRzQnlEZWZhdWx0QhEKD19hbGlhc19zaW5ndWxh'
    'ckIPCg1fYWxpYXNfcGx1cmFsQhEKD19lbmFibGVfcmVwbGllc0IZChdfY2FsZW5kYXJfbG9va2'
    'JhY2tfZGF5cw==');

@$core.Deprecated('Use serverInfoDescriptor instead')
const ServerInfo$json = {
  '1': 'ServerInfo',
  '2': [
    {'1': 'name', '3': 1, '4': 1, '5': 9, '9': 0, '10': 'name', '17': true},
    {'1': 'short_name', '3': 2, '4': 1, '5': 9, '9': 1, '10': 'shortName', '17': true},
    {'1': 'description', '3': 3, '4': 1, '5': 9, '9': 2, '10': 'description', '17': true},
    {'1': 'privacy_policy', '3': 4, '4': 1, '5': 9, '9': 3, '10': 'privacyPolicy', '17': true},
    {'1': 'logo', '3': 5, '4': 1, '5': 11, '6': '.rellm.ServerLogo', '9': 4, '10': 'logo', '17': true},
    {'1': 'web_user_interface', '3': 6, '4': 1, '5': 14, '6': '.rellm.WebUserInterface', '9': 5, '10': 'webUserInterface', '17': true},
    {'1': 'colors', '3': 7, '4': 1, '5': 11, '6': '.rellm.ServerColors', '9': 6, '10': 'colors', '17': true},
    {'1': 'media_policy', '3': 8, '4': 1, '5': 9, '9': 7, '10': 'mediaPolicy', '17': true},
    {'1': 'disable_countabilibar', '3': 9, '4': 1, '5': 8, '9': 8, '10': 'disableCountabilibar', '17': true},
  ],
  '8': [
    {'1': '_name'},
    {'1': '_short_name'},
    {'1': '_description'},
    {'1': '_privacy_policy'},
    {'1': '_logo'},
    {'1': '_web_user_interface'},
    {'1': '_colors'},
    {'1': '_media_policy'},
    {'1': '_disable_countabilibar'},
  ],
};

/// Descriptor for `ServerInfo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List serverInfoDescriptor = $convert.base64Decode(
    'CgpTZXJ2ZXJJbmZvEhcKBG5hbWUYASABKAlIAFIEbmFtZYgBARIiCgpzaG9ydF9uYW1lGAIgAS'
    'gJSAFSCXNob3J0TmFtZYgBARIlCgtkZXNjcmlwdGlvbhgDIAEoCUgCUgtkZXNjcmlwdGlvbogB'
    'ARIqCg5wcml2YWN5X3BvbGljeRgEIAEoCUgDUg1wcml2YWN5UG9saWN5iAEBEioKBGxvZ28YBS'
    'ABKAsyES5yZWxsbS5TZXJ2ZXJMb2dvSARSBGxvZ2+IAQESSgoSd2ViX3VzZXJfaW50ZXJmYWNl'
    'GAYgASgOMhcucmVsbG0uV2ViVXNlckludGVyZmFjZUgFUhB3ZWJVc2VySW50ZXJmYWNliAEBEj'
    'AKBmNvbG9ycxgHIAEoCzITLnJlbGxtLlNlcnZlckNvbG9yc0gGUgZjb2xvcnOIAQESJgoMbWVk'
    'aWFfcG9saWN5GAggASgJSAdSC21lZGlhUG9saWN5iAEBEjgKFWRpc2FibGVfY291bnRhYmlsaW'
    'JhchgJIAEoCEgIUhRkaXNhYmxlQ291bnRhYmlsaWJhcogBAUIHCgVfbmFtZUINCgtfc2hvcnRf'
    'bmFtZUIOCgxfZGVzY3JpcHRpb25CEQoPX3ByaXZhY3lfcG9saWN5QgcKBV9sb2dvQhUKE193ZW'
    'JfdXNlcl9pbnRlcmZhY2VCCQoHX2NvbG9yc0IPCg1fbWVkaWFfcG9saWN5QhgKFl9kaXNhYmxl'
    'X2NvdW50YWJpbGliYXI=');

@$core.Deprecated('Use serverLogoDescriptor instead')
const ServerLogo$json = {
  '1': 'ServerLogo',
  '2': [
    {'1': 'squareMediaId', '3': 1, '4': 1, '5': 9, '9': 0, '10': 'squareMediaId', '17': true},
    {'1': 'squareMediaIdDark', '3': 2, '4': 1, '5': 9, '9': 1, '10': 'squareMediaIdDark', '17': true},
    {'1': 'wideMediaId', '3': 3, '4': 1, '5': 9, '9': 2, '10': 'wideMediaId', '17': true},
    {'1': 'wideMediaIdDark', '3': 4, '4': 1, '5': 9, '9': 3, '10': 'wideMediaIdDark', '17': true},
  ],
  '8': [
    {'1': '_squareMediaId'},
    {'1': '_squareMediaIdDark'},
    {'1': '_wideMediaId'},
    {'1': '_wideMediaIdDark'},
  ],
};

/// Descriptor for `ServerLogo`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List serverLogoDescriptor = $convert.base64Decode(
    'CgpTZXJ2ZXJMb2dvEikKDXNxdWFyZU1lZGlhSWQYASABKAlIAFINc3F1YXJlTWVkaWFJZIgBAR'
    'IxChFzcXVhcmVNZWRpYUlkRGFyaxgCIAEoCUgBUhFzcXVhcmVNZWRpYUlkRGFya4gBARIlCgt3'
    'aWRlTWVkaWFJZBgDIAEoCUgCUgt3aWRlTWVkaWFJZIgBARItCg93aWRlTWVkaWFJZERhcmsYBC'
    'ABKAlIA1IPd2lkZU1lZGlhSWREYXJriAEBQhAKDl9zcXVhcmVNZWRpYUlkQhQKEl9zcXVhcmVN'
    'ZWRpYUlkRGFya0IOCgxfd2lkZU1lZGlhSWRCEgoQX3dpZGVNZWRpYUlkRGFyaw==');

@$core.Deprecated('Use customCSSConfigurationDescriptor instead')
const CustomCSSConfiguration$json = {
  '1': 'CustomCSSConfiguration',
  '2': [
    {'1': 'media_ids', '3': 1, '4': 3, '5': 9, '10': 'mediaIds'},
    {'1': 'custom_css', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'customCss', '17': true},
    {'1': 'force_light_theme', '3': 3, '4': 1, '5': 8, '10': 'forceLightTheme'},
    {'1': 'force_dark_theme', '3': 4, '4': 1, '5': 8, '10': 'forceDarkTheme'},
  ],
  '8': [
    {'1': '_custom_css'},
  ],
};

/// Descriptor for `CustomCSSConfiguration`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List customCSSConfigurationDescriptor = $convert.base64Decode(
    'ChZDdXN0b21DU1NDb25maWd1cmF0aW9uEhsKCW1lZGlhX2lkcxgBIAMoCVIIbWVkaWFJZHMSIg'
    'oKY3VzdG9tX2NzcxgCIAEoCUgAUgljdXN0b21Dc3OIAQESKgoRZm9yY2VfbGlnaHRfdGhlbWUY'
    'AyABKAhSD2ZvcmNlTGlnaHRUaGVtZRIoChBmb3JjZV9kYXJrX3RoZW1lGAQgASgIUg5mb3JjZU'
    'RhcmtUaGVtZUINCgtfY3VzdG9tX2Nzcw==');

@$core.Deprecated('Use customNavigationTabSetDescriptor instead')
const CustomNavigationTabSet$json = {
  '1': 'CustomNavigationTabSet',
  '2': [
    {'1': 'home', '3': 1, '4': 1, '5': 11, '6': '.rellm.CustomHomePage', '9': 0, '10': 'home', '17': true},
    {'1': 'tabs', '3': 2, '4': 3, '5': 11, '6': '.rellm.CustomNavigationTab', '10': 'tabs'},
    {'1': 'tab_style', '3': 3, '4': 1, '5': 14, '6': '.rellm.NavigationTabStyle', '10': 'tabStyle'},
  ],
  '8': [
    {'1': '_home'},
  ],
};

/// Descriptor for `CustomNavigationTabSet`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List customNavigationTabSetDescriptor = $convert.base64Decode(
    'ChZDdXN0b21OYXZpZ2F0aW9uVGFiU2V0Ei4KBGhvbWUYASABKAsyFS5yZWxsbS5DdXN0b21Ib2'
    '1lUGFnZUgAUgRob21liAEBEi4KBHRhYnMYAiADKAsyGi5yZWxsbS5DdXN0b21OYXZpZ2F0aW9u'
    'VGFiUgR0YWJzEjYKCXRhYl9zdHlsZRgDIAEoDjIZLnJlbGxtLk5hdmlnYXRpb25UYWJTdHlsZV'
    'IIdGFiU3R5bGVCBwoFX2hvbWU=');

@$core.Deprecated('Use customHomePageDescriptor instead')
const CustomHomePage$json = {
  '1': 'CustomHomePage',
  '2': [
    {'1': 'tab', '3': 1, '4': 1, '5': 14, '6': '.rellm.NavigationTab', '9': 0, '10': 'tab'},
    {'1': 'post_id', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'postId'},
    {'1': 'pinned_post_ids', '3': 3, '4': 3, '5': 9, '10': 'pinnedPostIds'},
    {'1': 'show_events_strip', '3': 4, '4': 1, '5': 8, '10': 'showEventsStrip'},
    {'1': 'default_events_strip_to_row', '3': 5, '4': 1, '5': 8, '10': 'defaultEventsStripToRow'},
    {'1': 'default_events_strip_calendar_display_mode', '3': 6, '4': 1, '5': 14, '6': '.rellm.CalendarDisplayMode', '10': 'defaultEventsStripCalendarDisplayMode'},
  ],
  '8': [
    {'1': 'target'},
  ],
};

/// Descriptor for `CustomHomePage`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List customHomePageDescriptor = $convert.base64Decode(
    'Cg5DdXN0b21Ib21lUGFnZRIoCgN0YWIYASABKA4yFC5yZWxsbS5OYXZpZ2F0aW9uVGFiSABSA3'
    'RhYhIZCgdwb3N0X2lkGAIgASgJSABSBnBvc3RJZBImCg9waW5uZWRfcG9zdF9pZHMYAyADKAlS'
    'DXBpbm5lZFBvc3RJZHMSKgoRc2hvd19ldmVudHNfc3RyaXAYBCABKAhSD3Nob3dFdmVudHNTdH'
    'JpcBI8ChtkZWZhdWx0X2V2ZW50c19zdHJpcF90b19yb3cYBSABKAhSF2RlZmF1bHRFdmVudHNT'
    'dHJpcFRvUm93EnUKKmRlZmF1bHRfZXZlbnRzX3N0cmlwX2NhbGVuZGFyX2Rpc3BsYXlfbW9kZR'
    'gGIAEoDjIaLnJlbGxtLkNhbGVuZGFyRGlzcGxheU1vZGVSJWRlZmF1bHRFdmVudHNTdHJpcENh'
    'bGVuZGFyRGlzcGxheU1vZGVCCAoGdGFyZ2V0');

@$core.Deprecated('Use customNavigationTabDescriptor instead')
const CustomNavigationTab$json = {
  '1': 'CustomNavigationTab',
  '2': [
    {'1': 'tab', '3': 1, '4': 1, '5': 14, '6': '.rellm.NavigationTab', '9': 0, '10': 'tab'},
    {'1': 'post_id', '3': 2, '4': 1, '5': 9, '9': 0, '10': 'postId'},
    {'1': 'is_profile', '3': 3, '4': 1, '5': 8, '9': 0, '10': 'isProfile'},
    {'1': 'emoji_icon', '3': 10, '4': 1, '5': 9, '9': 1, '10': 'emojiIcon'},
    {'1': 'icon_media_id', '3': 11, '4': 1, '5': 9, '9': 1, '10': 'iconMediaId'},
    {'1': 'title', '3': 12, '4': 1, '5': 9, '9': 2, '10': 'title', '17': true},
    {'1': 'path', '3': 13, '4': 1, '5': 9, '10': 'path'},
  ],
  '8': [
    {'1': 'target'},
    {'1': 'icon'},
    {'1': '_title'},
  ],
};

/// Descriptor for `CustomNavigationTab`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List customNavigationTabDescriptor = $convert.base64Decode(
    'ChNDdXN0b21OYXZpZ2F0aW9uVGFiEigKA3RhYhgBIAEoDjIULnJlbGxtLk5hdmlnYXRpb25UYW'
    'JIAFIDdGFiEhkKB3Bvc3RfaWQYAiABKAlIAFIGcG9zdElkEh8KCmlzX3Byb2ZpbGUYAyABKAhI'
    'AFIJaXNQcm9maWxlEh8KCmVtb2ppX2ljb24YCiABKAlIAVIJZW1vamlJY29uEiQKDWljb25fbW'
    'VkaWFfaWQYCyABKAlIAVILaWNvbk1lZGlhSWQSGQoFdGl0bGUYDCABKAlIAlIFdGl0bGWIAQES'
    'EgoEcGF0aBgNIAEoCVIEcGF0aEIICgZ0YXJnZXRCBgoEaWNvbkIICgZfdGl0bGU=');

@$core.Deprecated('Use serverColorsDescriptor instead')
const ServerColors$json = {
  '1': 'ServerColors',
  '2': [
    {'1': 'primary', '3': 1, '4': 1, '5': 13, '9': 0, '10': 'primary', '17': true},
    {'1': 'navigation', '3': 2, '4': 1, '5': 13, '9': 1, '10': 'navigation', '17': true},
    {'1': 'author', '3': 3, '4': 1, '5': 13, '9': 2, '10': 'author', '17': true},
    {'1': 'admin', '3': 4, '4': 1, '5': 13, '9': 3, '10': 'admin', '17': true},
    {'1': 'moderator', '3': 5, '4': 1, '5': 13, '9': 4, '10': 'moderator', '17': true},
  ],
  '8': [
    {'1': '_primary'},
    {'1': '_navigation'},
    {'1': '_author'},
    {'1': '_admin'},
    {'1': '_moderator'},
  ],
};

/// Descriptor for `ServerColors`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List serverColorsDescriptor = $convert.base64Decode(
    'CgxTZXJ2ZXJDb2xvcnMSHQoHcHJpbWFyeRgBIAEoDUgAUgdwcmltYXJ5iAEBEiMKCm5hdmlnYX'
    'Rpb24YAiABKA1IAVIKbmF2aWdhdGlvbogBARIbCgZhdXRob3IYAyABKA1IAlIGYXV0aG9yiAEB'
    'EhkKBWFkbWluGAQgASgNSANSBWFkbWluiAEBEiEKCW1vZGVyYXRvchgFIAEoDUgEUgltb2Rlcm'
    'F0b3KIAQFCCgoIX3ByaW1hcnlCDQoLX25hdmlnYXRpb25CCQoHX2F1dGhvckIICgZfYWRtaW5C'
    'DAoKX21vZGVyYXRvcg==');

@$core.Deprecated('Use webPushConfigDescriptor instead')
const WebPushConfig$json = {
  '1': 'WebPushConfig',
  '2': [
    {'1': 'public_vapid_key', '3': 1, '4': 1, '5': 9, '10': 'publicVapidKey'},
    {'1': 'private_vapid_key', '3': 2, '4': 1, '5': 9, '10': 'privateVapidKey'},
  ],
};

/// Descriptor for `WebPushConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List webPushConfigDescriptor = $convert.base64Decode(
    'Cg1XZWJQdXNoQ29uZmlnEigKEHB1YmxpY192YXBpZF9rZXkYASABKAlSDnB1YmxpY1ZhcGlkS2'
    'V5EioKEXByaXZhdGVfdmFwaWRfa2V5GAIgASgJUg9wcml2YXRlVmFwaWRLZXk=');

@$core.Deprecated('Use twilioConfigDescriptor instead')
const TwilioConfig$json = {
  '1': 'TwilioConfig',
  '2': [
    {'1': 'twilio_enabled', '3': 1, '4': 1, '5': 8, '10': 'twilioEnabled'},
    {'1': 'twilio_account_sid', '3': 3, '4': 1, '5': 9, '10': 'twilioAccountSid'},
    {'1': 'twilio_api_key_sid', '3': 5, '4': 1, '5': 9, '10': 'twilioApiKeySid'},
    {'1': 'twilio_api_key_secret', '3': 2, '4': 1, '5': 9, '10': 'twilioApiKeySecret'},
    {'1': 'twilio_from_number', '3': 4, '4': 1, '5': 9, '10': 'twilioFromNumber'},
    {'1': 'twilio_webhook_signing_key', '3': 6, '4': 1, '5': 9, '10': 'twilioWebhookSigningKey'},
    {'1': 'use_twilio_webhook_signing_key', '3': 7, '4': 1, '5': 8, '10': 'useTwilioWebhookSigningKey'},
  ],
};

/// Descriptor for `TwilioConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List twilioConfigDescriptor = $convert.base64Decode(
    'CgxUd2lsaW9Db25maWcSJQoOdHdpbGlvX2VuYWJsZWQYASABKAhSDXR3aWxpb0VuYWJsZWQSLA'
    'oSdHdpbGlvX2FjY291bnRfc2lkGAMgASgJUhB0d2lsaW9BY2NvdW50U2lkEisKEnR3aWxpb19h'
    'cGlfa2V5X3NpZBgFIAEoCVIPdHdpbGlvQXBpS2V5U2lkEjEKFXR3aWxpb19hcGlfa2V5X3NlY3'
    'JldBgCIAEoCVISdHdpbGlvQXBpS2V5U2VjcmV0EiwKEnR3aWxpb19mcm9tX251bWJlchgEIAEo'
    'CVIQdHdpbGlvRnJvbU51bWJlchI7Chp0d2lsaW9fd2ViaG9va19zaWduaW5nX2tleRgGIAEoCV'
    'IXdHdpbGlvV2ViaG9va1NpZ25pbmdLZXkSQgoedXNlX3R3aWxpb193ZWJob29rX3NpZ25pbmdf'
    'a2V5GAcgASgIUhp1c2VUd2lsaW9XZWJob29rU2lnbmluZ0tleQ==');

@$core.Deprecated('Use telnyxConfigDescriptor instead')
const TelnyxConfig$json = {
  '1': 'TelnyxConfig',
  '2': [
    {'1': 'telnyx_enabled', '3': 1, '4': 1, '5': 8, '10': 'telnyxEnabled'},
    {'1': 'telnyx_api_key', '3': 2, '4': 1, '5': 9, '10': 'telnyxApiKey'},
    {'1': 'telnyx_from_number', '3': 3, '4': 1, '5': 9, '10': 'telnyxFromNumber'},
    {'1': 'telnyx_messaging_profile_id', '3': 4, '4': 1, '5': 9, '10': 'telnyxMessagingProfileId'},
    {'1': 'telnyx_webhook_signing_key', '3': 5, '4': 1, '5': 9, '10': 'telnyxWebhookSigningKey'},
    {'1': 'use_telnyx_webhook_signing_key', '3': 6, '4': 1, '5': 8, '10': 'useTelnyxWebhookSigningKey'},
  ],
};

/// Descriptor for `TelnyxConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List telnyxConfigDescriptor = $convert.base64Decode(
    'CgxUZWxueXhDb25maWcSJQoOdGVsbnl4X2VuYWJsZWQYASABKAhSDXRlbG55eEVuYWJsZWQSJA'
    'oOdGVsbnl4X2FwaV9rZXkYAiABKAlSDHRlbG55eEFwaUtleRIsChJ0ZWxueXhfZnJvbV9udW1i'
    'ZXIYAyABKAlSEHRlbG55eEZyb21OdW1iZXISPQobdGVsbnl4X21lc3NhZ2luZ19wcm9maWxlX2'
    'lkGAQgASgJUhh0ZWxueXhNZXNzYWdpbmdQcm9maWxlSWQSOwoadGVsbnl4X3dlYmhvb2tfc2ln'
    'bmluZ19rZXkYBSABKAlSF3RlbG55eFdlYmhvb2tTaWduaW5nS2V5EkIKHnVzZV90ZWxueXhfd2'
    'ViaG9va19zaWduaW5nX2tleRgGIAEoCFIadXNlVGVsbnl4V2ViaG9va1NpZ25pbmdLZXk=');

@$core.Deprecated('Use birdConfigDescriptor instead')
const BirdConfig$json = {
  '1': 'BirdConfig',
  '2': [
    {'1': 'bird_enabled', '3': 1, '4': 1, '5': 8, '10': 'birdEnabled'},
    {'1': 'bird_access_key', '3': 2, '4': 1, '5': 9, '10': 'birdAccessKey'},
    {'1': 'bird_from', '3': 3, '4': 1, '5': 9, '10': 'birdFrom'},
    {'1': 'bird_region', '3': 4, '4': 1, '5': 9, '10': 'birdRegion'},
    {'1': 'bird_webhook_signing_key', '3': 5, '4': 1, '5': 9, '10': 'birdWebhookSigningKey'},
    {'1': 'use_bird_webhook_signing_key', '3': 6, '4': 1, '5': 8, '10': 'useBirdWebhookSigningKey'},
  ],
};

/// Descriptor for `BirdConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List birdConfigDescriptor = $convert.base64Decode(
    'CgpCaXJkQ29uZmlnEiEKDGJpcmRfZW5hYmxlZBgBIAEoCFILYmlyZEVuYWJsZWQSJgoPYmlyZF'
    '9hY2Nlc3Nfa2V5GAIgASgJUg1iaXJkQWNjZXNzS2V5EhsKCWJpcmRfZnJvbRgDIAEoCVIIYmly'
    'ZEZyb20SHwoLYmlyZF9yZWdpb24YBCABKAlSCmJpcmRSZWdpb24SNwoYYmlyZF93ZWJob29rX3'
    'NpZ25pbmdfa2V5GAUgASgJUhViaXJkV2ViaG9va1NpZ25pbmdLZXkSPgocdXNlX2JpcmRfd2Vi'
    'aG9va19zaWduaW5nX2tleRgGIAEoCFIYdXNlQmlyZFdlYmhvb2tTaWduaW5nS2V5');

@$core.Deprecated('Use stripeConfigDescriptor instead')
const StripeConfig$json = {
  '1': 'StripeConfig',
  '2': [
    {'1': 'stripe_enabled', '3': 1, '4': 1, '5': 8, '10': 'stripeEnabled'},
    {'1': 'stripe_secret_key', '3': 2, '4': 1, '5': 9, '10': 'stripeSecretKey'},
    {'1': 'stripe_publishable_key', '3': 3, '4': 1, '5': 9, '10': 'stripePublishableKey'},
    {'1': 'stripe_webhook_signing_secret', '3': 4, '4': 1, '5': 9, '10': 'stripeWebhookSigningSecret'},
  ],
};

/// Descriptor for `StripeConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List stripeConfigDescriptor = $convert.base64Decode(
    'CgxTdHJpcGVDb25maWcSJQoOc3RyaXBlX2VuYWJsZWQYASABKAhSDXN0cmlwZUVuYWJsZWQSKg'
    'oRc3RyaXBlX3NlY3JldF9rZXkYAiABKAlSD3N0cmlwZVNlY3JldEtleRI0ChZzdHJpcGVfcHVi'
    'bGlzaGFibGVfa2V5GAMgASgJUhRzdHJpcGVQdWJsaXNoYWJsZUtleRJBCh1zdHJpcGVfd2ViaG'
    '9va19zaWduaW5nX3NlY3JldBgEIAEoCVIac3RyaXBlV2ViaG9va1NpZ25pbmdTZWNyZXQ=');

@$core.Deprecated('Use postmarkConfigDescriptor instead')
const PostmarkConfig$json = {
  '1': 'PostmarkConfig',
  '2': [
    {'1': 'postmark_enabled', '3': 1, '4': 1, '5': 8, '10': 'postmarkEnabled'},
    {'1': 'postmark_server_token', '3': 2, '4': 1, '5': 9, '10': 'postmarkServerToken'},
    {'1': 'postmark_account_token', '3': 3, '4': 1, '5': 9, '10': 'postmarkAccountToken'},
    {'1': 'postmark_from_address', '3': 4, '4': 1, '5': 9, '10': 'postmarkFromAddress'},
    {'1': 'postmark_from_name', '3': 5, '4': 1, '5': 9, '10': 'postmarkFromName'},
    {'1': 'postmark_message_stream', '3': 6, '4': 1, '5': 9, '10': 'postmarkMessageStream'},
  ],
};

/// Descriptor for `PostmarkConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List postmarkConfigDescriptor = $convert.base64Decode(
    'Cg5Qb3N0bWFya0NvbmZpZxIpChBwb3N0bWFya19lbmFibGVkGAEgASgIUg9wb3N0bWFya0VuYW'
    'JsZWQSMgoVcG9zdG1hcmtfc2VydmVyX3Rva2VuGAIgASgJUhNwb3N0bWFya1NlcnZlclRva2Vu'
    'EjQKFnBvc3RtYXJrX2FjY291bnRfdG9rZW4YAyABKAlSFHBvc3RtYXJrQWNjb3VudFRva2VuEj'
    'IKFXBvc3RtYXJrX2Zyb21fYWRkcmVzcxgEIAEoCVITcG9zdG1hcmtGcm9tQWRkcmVzcxIsChJw'
    'b3N0bWFya19mcm9tX25hbWUYBSABKAlSEHBvc3RtYXJrRnJvbU5hbWUSNgoXcG9zdG1hcmtfbW'
    'Vzc2FnZV9zdHJlYW0YBiABKAlSFXBvc3RtYXJrTWVzc2FnZVN0cmVhbQ==');

@$core.Deprecated('Use sendgridConfigDescriptor instead')
const SendgridConfig$json = {
  '1': 'SendgridConfig',
  '2': [
    {'1': 'sendgrid_enabled', '3': 1, '4': 1, '5': 8, '10': 'sendgridEnabled'},
    {'1': 'sendgrid_api_key', '3': 2, '4': 1, '5': 9, '10': 'sendgridApiKey'},
    {'1': 'sendgrid_from_address', '3': 3, '4': 1, '5': 9, '10': 'sendgridFromAddress'},
    {'1': 'sendgrid_from_name', '3': 4, '4': 1, '5': 9, '10': 'sendgridFromName'},
    {'1': 'sendgrid_region', '3': 5, '4': 1, '5': 9, '10': 'sendgridRegion'},
  ],
};

/// Descriptor for `SendgridConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List sendgridConfigDescriptor = $convert.base64Decode(
    'Cg5TZW5kZ3JpZENvbmZpZxIpChBzZW5kZ3JpZF9lbmFibGVkGAEgASgIUg9zZW5kZ3JpZEVuYW'
    'JsZWQSKAoQc2VuZGdyaWRfYXBpX2tleRgCIAEoCVIOc2VuZGdyaWRBcGlLZXkSMgoVc2VuZGdy'
    'aWRfZnJvbV9hZGRyZXNzGAMgASgJUhNzZW5kZ3JpZEZyb21BZGRyZXNzEiwKEnNlbmRncmlkX2'
    'Zyb21fbmFtZRgEIAEoCVIQc2VuZGdyaWRGcm9tTmFtZRInCg9zZW5kZ3JpZF9yZWdpb24YBSAB'
    'KAlSDnNlbmRncmlkUmVnaW9u');

@$core.Deprecated('Use mailgunConfigDescriptor instead')
const MailgunConfig$json = {
  '1': 'MailgunConfig',
  '2': [
    {'1': 'mailgun_enabled', '3': 1, '4': 1, '5': 8, '10': 'mailgunEnabled'},
    {'1': 'mailgun_api_key', '3': 2, '4': 1, '5': 9, '10': 'mailgunApiKey'},
    {'1': 'mailgun_domain', '3': 3, '4': 1, '5': 9, '10': 'mailgunDomain'},
    {'1': 'mailgun_region', '3': 4, '4': 1, '5': 9, '10': 'mailgunRegion'},
    {'1': 'mailgun_from_address', '3': 5, '4': 1, '5': 9, '10': 'mailgunFromAddress'},
    {'1': 'mailgun_from_name', '3': 6, '4': 1, '5': 9, '10': 'mailgunFromName'},
  ],
};

/// Descriptor for `MailgunConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List mailgunConfigDescriptor = $convert.base64Decode(
    'Cg1NYWlsZ3VuQ29uZmlnEicKD21haWxndW5fZW5hYmxlZBgBIAEoCFIObWFpbGd1bkVuYWJsZW'
    'QSJgoPbWFpbGd1bl9hcGlfa2V5GAIgASgJUg1tYWlsZ3VuQXBpS2V5EiUKDm1haWxndW5fZG9t'
    'YWluGAMgASgJUg1tYWlsZ3VuRG9tYWluEiUKDm1haWxndW5fcmVnaW9uGAQgASgJUg1tYWlsZ3'
    'VuUmVnaW9uEjAKFG1haWxndW5fZnJvbV9hZGRyZXNzGAUgASgJUhJtYWlsZ3VuRnJvbUFkZHJl'
    'c3MSKgoRbWFpbGd1bl9mcm9tX25hbWUYBiABKAlSD21haWxndW5Gcm9tTmFtZQ==');

@$core.Deprecated('Use stalwartConfigDescriptor instead')
const StalwartConfig$json = {
  '1': 'StalwartConfig',
  '2': [
    {'1': 'stalwart_receiving_enabled', '3': 1, '4': 1, '5': 8, '10': 'stalwartReceivingEnabled'},
    {'1': 'stalwart_sending_enabled', '3': 2, '4': 1, '5': 8, '10': 'stalwartSendingEnabled'},
    {'1': 'stalwart_smtp_host', '3': 3, '4': 1, '5': 9, '10': 'stalwartSmtpHost'},
    {'1': 'stalwart_smtp_port', '3': 4, '4': 1, '5': 5, '10': 'stalwartSmtpPort'},
    {'1': 'stalwart_smtp_username', '3': 5, '4': 1, '5': 9, '10': 'stalwartSmtpUsername'},
    {'1': 'stalwart_smtp_password', '3': 6, '4': 1, '5': 9, '10': 'stalwartSmtpPassword'},
    {'1': 'stalwart_from_address', '3': 7, '4': 1, '5': 9, '10': 'stalwartFromAddress'},
    {'1': 'stalwart_from_name', '3': 8, '4': 1, '5': 9, '10': 'stalwartFromName'},
    {'1': 'stalwart_management_url', '3': 9, '4': 1, '5': 9, '10': 'stalwartManagementUrl'},
    {'1': 'stalwart_management_token', '3': 10, '4': 1, '5': 9, '10': 'stalwartManagementToken'},
  ],
};

/// Descriptor for `StalwartConfig`. Decode as a `google.protobuf.DescriptorProto`.
final $typed_data.Uint8List stalwartConfigDescriptor = $convert.base64Decode(
    'Cg5TdGFsd2FydENvbmZpZxI8ChpzdGFsd2FydF9yZWNlaXZpbmdfZW5hYmxlZBgBIAEoCFIYc3'
    'RhbHdhcnRSZWNlaXZpbmdFbmFibGVkEjgKGHN0YWx3YXJ0X3NlbmRpbmdfZW5hYmxlZBgCIAEo'
    'CFIWc3RhbHdhcnRTZW5kaW5nRW5hYmxlZBIsChJzdGFsd2FydF9zbXRwX2hvc3QYAyABKAlSEH'
    'N0YWx3YXJ0U210cEhvc3QSLAoSc3RhbHdhcnRfc210cF9wb3J0GAQgASgFUhBzdGFsd2FydFNt'
    'dHBQb3J0EjQKFnN0YWx3YXJ0X3NtdHBfdXNlcm5hbWUYBSABKAlSFHN0YWx3YXJ0U210cFVzZX'
    'JuYW1lEjQKFnN0YWx3YXJ0X3NtdHBfcGFzc3dvcmQYBiABKAlSFHN0YWx3YXJ0U210cFBhc3N3'
    'b3JkEjIKFXN0YWx3YXJ0X2Zyb21fYWRkcmVzcxgHIAEoCVITc3RhbHdhcnRGcm9tQWRkcmVzcx'
    'IsChJzdGFsd2FydF9mcm9tX25hbWUYCCABKAlSEHN0YWx3YXJ0RnJvbU5hbWUSNgoXc3RhbHdh'
    'cnRfbWFuYWdlbWVudF91cmwYCSABKAlSFXN0YWx3YXJ0TWFuYWdlbWVudFVybBI6ChlzdGFsd2'
    'FydF9tYW5hZ2VtZW50X3Rva2VuGAogASgJUhdzdGFsd2FydE1hbmFnZW1lbnRUb2tlbg==');

