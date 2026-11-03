import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';

/// Guarda un archivo en el dispositivo. Devuelve false si el usuario canceló.
typedef FileSaver =
    Future<bool> Function(String fileName, Uint8List bytes, String mimeType);

/// Web: lo descarga como cualquier archivo. Celular/escritorio: pregunta
/// dónde guardarlo.
Future<bool> saveFileToDevice(
  String fileName,
  Uint8List bytes,
  String mimeType,
) async {
  final uri = await FilePicker.saveFile(
    fileName: fileName,
    bytes: bytes,
    mimeType: mimeType,
    dialogTitle: 'Guardar $fileName',
  );
  return uri != null;
}

/// El que usa la app. Los tests lo cambian para no abrir diálogos nativos.
FileSaver fileSaver = saveFileToDevice;

const xlsxMime =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
