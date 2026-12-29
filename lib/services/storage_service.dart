import 'dart:io';

import 'package:flutter/services.dart';
import 'package:media_store_plus/media_store_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// Handles temporary workspace files and saving finished media to
/// Android's public `Downloads/StreamVault` directory (Scoped Storage safe).
class StorageService {
  StorageService();

  static const String appFolderName = 'StreamVault';
  static const String publicDisplayPath = 'Downloads/StreamVault';

  final MediaStore _mediaStore = MediaStore();

  /// Requests legacy storage permission on Android 9 and below.
  /// Android 10+ writes to Downloads via MediaStore without broad permissions.
  Future<bool> ensureWritePermission() async {
    if (!Platform.isAndroid) return true;

    final sdkInt = await _mediaStore.getPlatformSDKInt();
    if (sdkInt >= 29) {
      return true;
    }
    final status = await Permission.storage.request();
    return status.isGranted || status.isLimited;
  }

  /// Creates and returns a temporary working directory for a single download job.
  Future<Directory> createJobTempDir(String jobId) async {
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'streamvault_jobs', jobId));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Saves a completed file from temp storage into Android public `Downloads/StreamVault`.
  /// Returns the saved display path or URI string.
  Future<String> saveToPublicDownloads({
    required String tempFilePath,
    required String desiredFileName,
  }) async {
    final sourceFile = File(tempFilePath);
    if (!await sourceFile.exists()) {
      throw const FileSystemException('Temporary output file not found.');
    }

    if (Platform.isAndroid) {
      final hasPerm = await ensureWritePermission();
      if (!hasPerm) {
        throw const FileSystemException(
          'Storage permission denied. Please allow storage access in Settings.',
        );
      }

      // Ensure MediaStore.appFolder is always populated (even after hot restart).
      if (MediaStore.appFolder.isEmpty) {
        MediaStore.appFolder = appFolderName;
      }

      // Ensure temp file carries the desired final name so MediaStore preserves it.
      final targetTempPath = p.join(
        sourceFile.parent.path,
        desiredFileName,
      );
      File fileToSave = sourceFile;
      if (p.normalize(sourceFile.path) != p.normalize(targetTempPath)) {
        fileToSave = await sourceFile.copy(targetTempPath);
      }

      final saveInfo = await _mediaStore.saveFile(
        tempFilePath: fileToSave.path,
        dirType: DirType.download,
        dirName: DirName.download,
        relativePath: appFolderName,
      );

      final actualName = (saveInfo != null && saveInfo.name.isNotEmpty)
          ? saveInfo.name
          : desiredFileName;
      final directPath =
          '/storage/emulated/0/Download/$appFolderName/$actualName';
      if (await File(directPath).exists()) {
        await _triggerMediaScan(directPath);
        return directPath;
      }
      return saveInfo?.uri.toString() ?? directPath;
    }

    // Fallback for non-Android desktop testing
    final downloads = await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    final outDir = Directory(p.join(downloads.path, appFolderName));
    if (!await outDir.exists()) {
      await outDir.create(recursive: true);
    }
    final dest = File(p.join(outDir.path, desiredFileName));
    await sourceFile.copy(dest.path);
    return dest.path;
  }

  Future<void> _triggerMediaScan(String filePath) async {
    try {
      const channel = MethodChannel('com.streamvault.mobile/foreground_download');
      await channel.invokeMethod<void>('scanFile', {'path': filePath});
    } catch (_) {
      // Best-effort MediaScanner notification.
    }
  }

  /// Deletes all temporary files belonging to a job (used on completion/failure/cancel).
  Future<void> cleanupJobTemp(String jobId) async {
    try {
      final base = await getTemporaryDirectory();
      final dir = Directory(p.join(base.path, 'streamvault_jobs', jobId));
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }

  Future<void> safeDeleteFile(String? filePath) async {
    if (filePath == null || filePath.isEmpty) return;
    try {
      final file = File(filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Best-effort cleanup.
    }
  }
}
