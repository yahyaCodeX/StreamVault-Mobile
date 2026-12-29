/// Formatting helpers for byte counts, speeds, durations, and filenames.
class Formatters {
  Formatters._();

  static String bytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }
    final decimals = unitIndex == 0 ? 0 : (value >= 100 ? 0 : 1);
    return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
  }

  static String speed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '—';
    return '${bytes(bytesPerSec.round())}/s';
  }

  static String duration(Duration? d) {
    if (d == null) return '—';
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60);
    final seconds = d.inSeconds.remainder(60);
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  static String eta(int? seconds) {
    if (seconds == null || seconds < 0) return '—';
    if (seconds == 0) return '0s';
    if (seconds < 60) return '${seconds}s';
    final mins = seconds ~/ 60;
    final secs = seconds % 60;
    if (mins < 60) {
      return secs == 0 ? '${mins}m' : '${mins}m ${secs}s';
    }
    final hrs = mins ~/ 60;
    final remMins = mins % 60;
    return '${hrs}h ${remMins}m';
  }

  static String sanitizeFileName(String raw, {int maxLength = 80}) {
    var cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|#%]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    cleaned = cleaned.replaceAll(RegExp(r'[.\s]+$'), '');
    if (cleaned.isEmpty) cleaned = 'streamvault_media';
    if (cleaned.length > maxLength) {
      cleaned = cleaned.substring(0, maxLength).trim();
    }
    return cleaned;
  }

  static String heightToLabel(int height) {
    if (height >= 2160) return '4K';
    if (height >= 1440) return '1440p';
    if (height >= 1080) return '1080p';
    if (height >= 720) return '720p';
    if (height >= 480) return '480p';
    if (height >= 360) return '360p';
    return '${height}p';
  }
}
