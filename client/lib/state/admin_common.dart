import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../models/models.dart';

String adminErrorMessage(Object error, String fallback) {
  if (error is ApiError) return error.message;
  if (error is FormatException) return error.message;
  if (error is SocketException) return '无法连接服务器，请检查网络';
  final text = error.toString();
  if (text.startsWith('Exception: ')) return text.substring(11);
  return text.isEmpty ? fallback : text;
}

class PickedFileData {
  const PickedFileData({required this.name, required this.bytes});

  final String name;
  final Uint8List bytes;

  int get size => bytes.length;
}

Future<PickedFileData?> pickAdminFile({
  List<String> extensions = const <String>[],
  List<String> mimeTypes = const <String>[],
  String label = '选择文件',
}) async {
  final groups = <XTypeGroup>[];
  if (extensions.isNotEmpty || mimeTypes.isNotEmpty) {
    groups.add(
      XTypeGroup(
        label: label,
        extensions: extensions.isEmpty ? null : extensions,
        mimeTypes: mimeTypes.isEmpty ? null : mimeTypes,
      ),
    );
  }
  final file = await openFile(acceptedTypeGroups: groups);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  return PickedFileData(name: file.name, bytes: bytes);
}

Future<PickedFileData?> pickScriptFile({String label = '选择插件脚本'}) {
  return pickAdminFile(
    extensions: const <String>['js', 'cjs'],
    mimeTypes: const <String>[
      'application/javascript',
      'text/javascript',
      'application/octet-stream',
    ],
    label: label,
  );
}
