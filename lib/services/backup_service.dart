import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../core/database/app_database.dart';
import '../core/l10n/app_language.dart';
import 'tachibk_importer.dart';

class BackupService {
  BackupService({AppDatabase? db}) : _db = db ?? AppDatabase.instance;

  final AppDatabase _db;

  Future<String?> exportBackupToFile() async {
    final data = await _db.exportBackupData();
    final encoded = const JsonEncoder.withIndent('  ').convert(data);
    final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final fileName = 'lxvoid_aksara_backup_$timestamp.json';
    final bytes = Uint8List.fromList(utf8.encode(encoded));

    final savedUri = await FilePicker.saveFile(
      dialogTitle: tr(
        'Simpan Backup Lxvoid Aksara',
        'Save Lxvoid Aksara backup',
      ),
      fileName: fileName,
      bytes: bytes,
      mimeType: 'application/json',
    );
    if (savedUri == null) return null;
    return savedUri.isScheme('file')
        ? savedUri.toFilePath()
        : savedUri.toString();
  }

  Future<bool> restoreBackupFromFile() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: tr(
        'Pilih File Backup Lxvoid Aksara (.json)',
        'Choose Lxvoid Aksara backup file (.json)',
      ),
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (picked == null) return false;

    final raw = utf8.decode(await picked.readAsBytes());

    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        tr('Format file backup tidak valid', 'Invalid backup file format'),
      );
    }
    await _db.importBackupData(decoded);
    return true;
  }

  /// Imports a Mihon / Tachiyomi `.tachibk` or `.proto.gz` backup file.
  Future<TachibkImportResult?> importMihonBackupFromFile() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: tr(
        'Pilih File Backup Mihon / Tachiyomi (.tachibk)',
        'Choose Mihon / Tachiyomi backup (.tachibk)',
      ),
      type: Platform.isAndroid ? FileType.any : FileType.custom,
      allowedExtensions:
          Platform.isAndroid ? null : const ['tachibk', 'gz', 'proto'],
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    return TachibkImporter.importBytes(bytes, db: _db);
  }

  /// Writes a portable sync snapshot into a shared folder (Google Drive / OneDrive / Syncthing)
  /// so Android & Windows can sync Library, Categories, Chapters & History in one tap.
  Future<String> exportSyncSnapshot(String syncFolderPath) async {
    final dir = Directory(syncFolderPath.trim());
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final data = await _db.exportBackupData();
    final encoded = const JsonEncoder.withIndent('  ').convert(data);
    final filePath = p.join(dir.path, 'lxvoid_aksara_sync.json');
    await File(filePath).writeAsString(encoded);
    return filePath;
  }

  Future<bool> importSyncSnapshot(String syncFolderPath) async {
    var file = File(p.join(syncFolderPath.trim(), 'lxvoid_aksara_sync.json'));
    if (!await file.exists()) {
      final legacy = File(p.join(syncFolderPath.trim(), 'komiflow_sync.json'));
      if (await legacy.exists()) {
        file = legacy;
      } else {
        throw FileSystemException(
          tr(
            'Belum ada file lxvoid_aksara_sync.json di folder sinkronisasi',
            'No lxvoid_aksara_sync.json file found in the sync folder yet',
          ),
          file.path,
        );
      }
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw FormatException(
        tr(
          'Format snapshot sinkronisasi tidak valid',
          'Invalid sync snapshot format',
        ),
      );
    }
    await _db.importBackupData(decoded);
    return true;
  }
}
