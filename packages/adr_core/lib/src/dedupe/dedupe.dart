/// De-duplication: merges device identities from every source into canonical
/// devices by normalized MAC, native ID links, short hostname, then IP.
///
/// It holds the following:
/// 1. [DeviceMerger], which turns identities into [Device]s with stable IDs
///    and raises [DedupeReviewItem]s for the review queue. IP alone never
///    merges, because of DHCP.
/// 2. [ManualLink] and [ManualSplit], the commander's merge and keep-apart
///    decisions, and the [CrossReference] convention adapters use to link
///    a device to its ID in another source.
///
/// Marking which baseline hosts other sources already report is
/// `markCoverage` in adr_netscan.
library;

import '../model/device.dart';

export 'dedupe_review.dart';
export 'device_merger.dart';
export 'manual_rules.dart';
