import 'dart:io';

import 'package:shen_view/src/application/file_association_formats.dart';

const macosDocumentTypes = <String, (String, String)>{
  'public.jpeg': ('jpg jpeg jpe', 'public.image'),
  // LaunchServices does not merge extra filename tags into system-owned types.
  'app.shenview.jfif': ('jfif', 'public.jpeg'),
  'public.png': ('png', 'public.image'),
  'app.shenview.apng': ('apng', 'public.png'),
  'com.compuserve.gif': ('gif', 'public.image'),
  'org.webmproject.webp': ('webp', 'public.image'),
  'com.microsoft.bmp': ('bmp', 'public.image'),
  'com.microsoft.dds': ('dds', 'public.image'),
  'com.microsoft.ico': ('ico', 'public.image'),
  'public.tiff': ('tif tiff', 'public.image'),
  'public.heic': ('heic', 'public.image'),
  'public.heif': ('heif hif', 'public.image'),
  'public.heics': ('heics', 'public.image'),
  'public.heifs': ('heifs', 'public.image'),
  'public.avif': ('avif', 'public.image'),
  'app.shenview.avis': ('avis', 'public.avif'),
  'public.jpeg-xl': ('jxl', 'public.image'),
  'com.adobe.photoshop-image': ('psd', 'public.image'),
  'public.svg-image': ('svg', 'public.image'),
  'com.canon.cr2-raw-image': ('cr2', 'public.camera-raw-image'),
  'com.nikon.raw-image': ('nef', 'public.camera-raw-image'),
  'com.sony.arw-raw-image': ('arw', 'public.camera-raw-image'),
  'com.adobe.raw-image': ('dng', 'public.camera-raw-image'),
  'com.ilm.openexr-image': ('exr', 'public.image'),
  'public.radiance': ('hdr', 'public.image'),
  'public.zip-archive': ('zip', 'public.archive'),
  'com.rarlab.rar-archive': ('rar', 'public.archive'),
  'org.7-zip.7-zip-archive': ('7z', 'public.archive'),
  'public.tar-archive': ('tar', 'public.archive'),
  'com.shenview.cbz': ('cbz', 'public.zip-archive'),
  'com.shenview.cbr': ('cbr', 'com.rarlab.rar-archive'),
  'com.shenview.cb7': ('cb7', 'org.7-zip.7-zip-archive'),
  'com.shenview.cbt': ('cbt', 'public.tar-archive'),
};

String macosDocumentTypesXml() {
  final extensions = macosDocumentTypes.values
      .expand((group) => group.$1.split(' '))
      .toSet();
  if (extensions.length != FileAssociationFormats.all.length ||
      !extensions.containsAll(FileAssociationFormats.all)) {
    throw StateError('macOS document types must match FileAssociationFormats');
  }
  String strings(Iterable<String> values) =>
      values.map((value) => '<string>$value</string>').join();
  final documents = macosDocumentTypes.entries
      .map(
        (entry) =>
            '''\t\t<dict>
\t\t\t<key>CFBundleTypeName</key><string>${entry.value.$1.split(' ').first.toUpperCase()} file</string>
\t\t\t<key>CFBundleTypeRole</key><string>Viewer</string>
\t\t\t<key>LSHandlerRank</key><string>Alternate</string>
\t\t\t<key>CFBundleTypeExtensions</key><array>${strings(entry.value.$1.split(' '))}</array>
\t\t\t<key>LSItemContentTypes</key><array><string>${entry.key}</string></array>
\t\t</dict>''',
      )
      .join('\n');
  final imported = macosDocumentTypes.entries
      .map(
        (entry) =>
            '''\t\t<dict>
\t\t\t<key>UTTypeIdentifier</key><string>${entry.key}</string>
\t\t\t<key>UTTypeConformsTo</key><array><string>${entry.value.$2}</string></array>
\t\t\t<key>UTTypeTagSpecification</key><dict>
\t\t\t\t<key>public.filename-extension</key><array>${strings(entry.value.$1.split(' '))}</array>
\t\t\t</dict>
\t\t</dict>''',
      )
      .join('\n');
  return '\t<key>CFBundleDocumentTypes</key>\n\t<array>\n$documents\n\t</array>\n\t<key>UTImportedTypeDeclarations</key>\n\t<array>\n$imported\n\t</array>';
}

void main(List<String> arguments) {
  final file = File('macos/Runner/Info.plist');
  final source = file.readAsStringSync().replaceAll('\r\n', '\n');
  const begin =
      '\t<!-- Generated document types: tool/macos_document_types.dart -->';
  const end = '\t<!-- End generated document types -->';
  final generated = '$begin\n${macosDocumentTypesXml()}\n$end';
  final updated = source.replaceFirst(
    RegExp('$begin[\\s\\S]*?$end'),
    generated,
  );
  if (!updated.contains(generated)) {
    throw StateError('Missing document type markers');
  }
  if (arguments.contains('--check')) {
    if (updated != source) {
      throw StateError('Run dart run tool/macos_document_types.dart');
    }
  } else {
    file.writeAsStringSync(updated);
  }
}
