import 'package:flutter/foundation.dart';

enum SortOrder {
  nameAscending,
  nameDescending,
  modifiedNewest,
  modifiedOldest,
  fileSystem,
  sizeAscending,
  sizeDescending,
}

enum FileNameSortMode { natural, lexicographic }

SortOrder normalizeArchiveSortOrder(SortOrder order) =>
    order == SortOrder.fileSystem ? SortOrder.nameAscending : order;

const sortOrderOptions = <SortOrder>[
  SortOrder.fileSystem,
  SortOrder.nameAscending,
  SortOrder.nameDescending,
  SortOrder.sizeAscending,
  SortOrder.sizeDescending,
  SortOrder.modifiedNewest,
  SortOrder.modifiedOldest,
];

const archiveSortOrderOptions = <SortOrder>[
  SortOrder.nameAscending,
  SortOrder.nameDescending,
  SortOrder.sizeAscending,
  SortOrder.sizeDescending,
  SortOrder.modifiedNewest,
  SortOrder.modifiedOldest,
];

List<SortOrder> folderSortOrderOptions(TargetPlatform platform) =>
    platform == TargetPlatform.macOS
    ? archiveSortOrderOptions
    : sortOrderOptions;

SortOrder normalizeFolderSortOrder(SortOrder order, TargetPlatform platform) =>
    platform == TargetPlatform.macOS && order == SortOrder.fileSystem
    ? SortOrder.nameAscending
    : order;
