import 'utils.dart';

/// User choices inside the in-app version update prompt dialog.
enum AppUpdatePromptAction { update, later, skip }

/// SharedPreferences key storing a version tag explicitly skipped by the user.
const skippedUpdateTagKey = 'skipped_update_tag';

/// Static update manifest hosted on VynBox's official GitHub Pages CDN.
const officialUpdateFeedUrl =
    'https://lcy040109.github.io/VynBox/updates/latest.json';

/// Official VynBox download center fallback URL.
const officialDownloadPageUrl = 'https://lcy040109.github.io/VynBox/#download';

/// Normalizes a raw release tag (e.g. `2.1.2` or `v2.1.2`) to `v2.1.2`.
String normalizeVersionTag(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  return trimmed.startsWith('v') || trimmed.startsWith('V')
      ? 'v${trimmed.substring(1)}'
      : 'v$trimmed';
}

/// Strips a leading `v`/`V` prefix from a version string.
String stripVersionPrefix(String raw) {
  final trimmed = raw.trim();
  if (trimmed.startsWith('v') || trimmed.startsWith('V')) {
    return trimmed.substring(1);
  }
  return trimmed;
}

/// Returns true when [remoteTag] is newer than [currentVersion].
bool isNewerVersion({
  required String remoteTag,
  required String currentVersion,
  bool isCurrentPreRelease = false,
}) {
  final remoteClean = stripVersionPrefix(remoteTag);
  final currentClean = stripVersionPrefix(currentVersion);
  if (remoteClean.isEmpty || currentClean.isEmpty) return false;
  final compared = utils.compareVersions(remoteClean, currentClean);
  return compared > 0 || (compared == 0 && isCurrentPreRelease);
}

/// Parses a `latest.json` update feed payload into the unified update map
/// expected by `AppControllerUpdate`, or returns `null` when up to date.
Map<String, dynamic>? parseUpdateFeedPayload(
  Map<String, dynamic> payload, {
  required String currentVersion,
  bool isCurrentPreRelease = false,
}) {
  final rawTag = (payload['tag'] ?? payload['tag_name'] ?? '').toString().trim();
  final tagName = normalizeVersionTag(rawTag);
  if (tagName.isEmpty) return null;
  if (!isNewerVersion(
    remoteTag: tagName,
    currentVersion: currentVersion,
    isCurrentPreRelease: isCurrentPreRelease,
  )) {
    return null;
  }

  final htmlUrl = (payload['htmlUrl'] ?? payload['html_url'] ?? '')
      .toString()
      .trim();
  final title = (payload['releaseName'] ?? payload['name'] ?? '')
      .toString()
      .trim();
  final notes = (payload['releaseNotes'] ?? payload['body'] ?? '')
      .toString()
      .trim();
  final publishedAt = (payload['publishedAt'] ?? payload['published_at'] ?? '')
      .toString()
      .trim();

  return {
    'tag_name': tagName,
    'html_url': htmlUrl.isNotEmpty ? htmlUrl : officialDownloadPageUrl,
    if (title.isNotEmpty) 'title': title,
    if (notes.isNotEmpty) 'notes': notes,
    if (publishedAt.isNotEmpty) 'published_at': publishedAt,
    'source': 'feed',
  };
}

/// Determines whether an automatic in-app update dialog should pop up.
///
/// - Never pops up twice for the same tag in the same session ([promptedTag]).
/// - Respects the user's explicit "跳过此版本" choice ([skippedTag]) for that
///   exact tag, while automatically prompting again when a newer tag ships.
bool shouldAutoPromptUpdate({
  required String tagName,
  String? skippedTag,
  String? promptedTag,
}) {
  final normalized = normalizeVersionTag(tagName);
  if (normalized.isEmpty) return false;
  if (promptedTag != null && normalizeVersionTag(promptedTag) == normalized) {
    return false;
  }
  if (skippedTag != null && normalizeVersionTag(skippedTag) == normalized) {
    return false;
  }
  return true;
}
