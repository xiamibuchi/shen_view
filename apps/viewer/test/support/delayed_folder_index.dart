import 'dart:async';

import 'package:shen_view/src/application/folder_index_service.dart';
import 'package:shen_view/src/application/decode_request.dart';
import 'package:shen_view/src/domain/folder_index_result.dart';
import 'package:shen_view/src/domain/folder_browse_mode.dart';
import 'package:shen_view/src/domain/viewer_settings.dart';

class DelayedIndex extends FolderIndexService {
  final calls = <Completer<FolderIndexResult>>[];

  @override
  Future<FolderIndexResult> indexResult(
    String folderPath, {
    SortOrder sortOrder = SortOrder.nameAscending,
    FileNameSortMode fileNameSortMode = FileNameSortMode.natural,
    FolderBrowseMode browseMode = FolderBrowseMode.currentFolder,
    bool scanUnknownExtensions = false,
    int maxDepth = FolderIndexService.defaultMaxDepth,
    int maxImages = FolderIndexService.defaultMaxImages,
    int maxDirectories = FolderIndexService.defaultMaxDirectories,
    bool resolveFolderOrder = true,
    DecodeRequest? request,
    void Function(FolderScanProgress)? onProgress,
  }) {
    final call = Completer<FolderIndexResult>();
    calls.add(call);
    return call.future;
  }
}
