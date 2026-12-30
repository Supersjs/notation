import 'dart:async';

/// Lets whoever started a piece of work count the requests an AI provider sends for it, those the provider makes again on its own
/// (after "too many requests") included, and stop one before it goes out. The meter travels with the zone, so nothing between the two
/// has to hand it on.

const _meter = #aiRequestMeter;

/// Runs [body] with [sending] told of each request sent in it; [sending] throws to keep one from going out.
Future<T> meteringRequests<T>(Future<void> Function() sending, Future<T> Function() body) => runZoned(body, zoneValues: {_meter: sending});

/// To be called by a provider just before it sends a request. Without a meter it does nothing.
Future<void> aiRequestSending() async {
  final sending = Zone.current[_meter];
  if (sending is Future<void> Function()) await sending();
}
