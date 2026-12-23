import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'auth_service.dart';

/// A CV that was picked and uploaded.
class UploadedCv {
  const UploadedCv({required this.id, required this.name});

  /// Id of the document in the `cvs` collection.
  final String id;
  final String name;
}

/// Saves CVs in Cloud Firestore (works on the free Spark plan, which has no
/// Firebase Storage).
///
/// A Firestore document can hold at most 1 MB, so the file is cut into
/// pieces of 700 KB:
///   cvs/{cvId}                 -> ownerId, name, contentType, size, chunkCount,
///                                 sharedWith (employers applied to)
///   cvs/{cvId}/chunks/{0,1,..} -> data (the bytes of that piece)
class CvService {
  CvService._();

  static const maxBytes = 5 * 1024 * 1024; // 5 MB
  /// PDF only, so every CV can be shown inside the app.
  static const allowedExtensions = ['pdf'];
  static const _chunkSize = 700 * 1024;
  static const _timeout = Duration(seconds: 60);

  static final _cvs = FirebaseFirestore.instance.collection('cvs');

  static const _contentTypes = {
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  };

  /// Opens the file picker. Returns null if the user closed it.
  /// Throws a [CvException] with a readable message for a bad file.
  static Future<PlatformFile?> pick() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Choose your CV',
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
    );
    if (file == null) return null;

    final ext = (file.extension ?? '').toLowerCase();
    if (!allowedExtensions.contains(ext)) {
      throw const CvException('Please choose a PDF file. In Word use File > Save as > PDF.');
    }
    final size = await file.length();
    if (size != null && size > maxBytes) {
      throw const CvException('The CV is larger than 5 MB. Please choose a smaller file.');
    }
    return file;
  }

  /// Uploads [file] in pieces and returns the id of the new CV.
  ///
  /// Every upload is a new document, so applications that were already sent
  /// keep the CV that was attached at that time.
  static Future<UploadedCv> upload(PlatformFile file) async {
    final uid = AuthService.currentUser!.uid;
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) throw const CvException('This file is empty.');
    if (bytes.length > maxBytes) {
      throw const CvException('The CV is larger than 5 MB. Please choose a smaller file.');
    }

    final ext = (file.extension ?? 'pdf').toLowerCase();
    final chunkCount = (bytes.length / _chunkSize).ceil();
    final cvRef = _cvs.doc();

    try {
      // The main document first: the security rules check its owner before
      // they accept the pieces.
      await cvRef.set({
        'ownerId': uid,
        'name': file.name,
        'ext': ext,
        'contentType': _contentTypes[ext] ?? 'application/octet-stream',
        'size': bytes.length,
        'chunkCount': chunkCount,
        'createdAt': FieldValue.serverTimestamp(),
      }).timeout(_timeout);

      for (var i = 0; i < chunkCount; i++) {
        final start = i * _chunkSize;
        final end = (start + _chunkSize).clamp(0, bytes.length);
        await cvRef.collection('chunks').doc('$i').set({
          'index': i,
          'data': Blob(Uint8List.sublistView(bytes, start, end)),
        }).timeout(_timeout);
      }
    } on FirebaseException catch (e) {
      throw CvException(
        e.code == 'permission-denied'
            ? 'Upload blocked by Firestore rules. Publish the rules from firestore.rules.'
            : 'Upload failed: ${e.message ?? e.code}',
      );
    } on Exception catch (e) {
      if (e is CvException) rethrow;
      throw const CvException('Upload took too long. Check your internet and try again.');
    }

    return UploadedCv(id: cvRef.id, name: file.name);
  }

  /// Downloads all pieces of a CV and joins them back into one file.
  static Future<CvFile> download(String cvId) async {
    final cvRef = _cvs.doc(cvId);
    final info = (await cvRef.get().timeout(_timeout)).data();
    if (info == null) throw const CvException('This CV no longer exists.');

    final chunks = await cvRef.collection('chunks').get().timeout(_timeout);
    final pieces = [...chunks.docs]
      ..sort((a, b) => (a.data()['index'] as num).compareTo(b.data()['index'] as num));

    final expected = (info['chunkCount'] as num?)?.toInt() ?? pieces.length;
    if (pieces.isEmpty || pieces.length != expected) {
      throw CvException(
        'This CV was not uploaded completely (${pieces.length} of $expected parts). '
        'Ask the applicant to upload it again.',
      );
    }

    final builder = BytesBuilder(copy: false);
    for (final piece in pieces) {
      builder.add((piece.data()['data'] as Blob).bytes);
    }

    final name = info['name'] as String? ?? 'cv.pdf';
    final ext = (info['ext'] as String? ?? name.split('.').last).toLowerCase();
    return CvFile(
      id: cvId,
      name: name,
      ext: ext,
      contentType: info['contentType'] as String? ?? _contentTypes[ext] ?? '',
      bytes: builder.takeBytes(),
    );
  }

  /// Saves the CV on the phone and opens it in another app
  /// (used for Word files, which cannot be shown inside CareerMate).
  static Future<void> openExternally(CvFile cv) async {
    final safe = cv.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final dir = await getTemporaryDirectory();
    final path = '${dir.path}/${cv.id}_$safe';
    await File(path).writeAsBytes(cv.bytes, flush: true);

    final result = await OpenFilex.open(path, type: cv.contentType);
    if (result.type != ResultType.done) {
      throw CvException(
        result.type == ResultType.noAppToOpen
            ? 'No app on this phone can open this file. Install a PDF / Word viewer.'
            : 'Could not open the CV: ${result.message}',
      );
    }
  }
}

/// A downloaded CV.
class CvFile {
  const CvFile({
    required this.id,
    required this.name,
    required this.ext,
    required this.contentType,
    required this.bytes,
  });

  final String id;
  final String name;
  final String ext;
  final String contentType;
  final Uint8List bytes;

  bool get isPdf => ext == 'pdf';
}

class CvException implements Exception {
  const CvException(this.message);

  final String message;

  @override
  String toString() => message;
}
