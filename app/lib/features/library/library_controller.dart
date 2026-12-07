import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../reader/pdf_search_service.dart';

/// Immutable UI state for the ScanIt document library.
@immutable
class LibraryState {
  const LibraryState({
    this.folders = const [],
    this.documents = const [],
    this.totalDocumentCount = 0,
    this.selectedFolderId,
    this.searchQuery = '',
    this.sortOrder = DocumentSortOrder.updatedDesc,
    this.isGridView = true,
    this.selectedDocumentIds = const {},
    this.activeDocumentId,
  });

  final List<Folder> folders;
  final List<ScanDocument> documents;
  final int totalDocumentCount;
  final String? selectedFolderId;
  final String searchQuery;
  final DocumentSortOrder sortOrder;
  final bool isGridView;
  final Set<String> selectedDocumentIds;
  final String? activeDocumentId;

  bool get isSelectionMode => selectedDocumentIds.isNotEmpty;

  ScanDocument? get activeDocument {
    if (documents.isEmpty) return null;
    if (activeDocumentId != null) {
      for (final doc in documents) {
        if (doc.id == activeDocumentId) return doc;
      }
    }
    return documents.first;
  }

  LibraryState copyWith({
    List<Folder>? folders,
    List<ScanDocument>? documents,
    int? totalDocumentCount,
    String? selectedFolderId,
    bool clearSelectedFolderId = false,
    String? searchQuery,
    DocumentSortOrder? sortOrder,
    bool? isGridView,
    Set<String>? selectedDocumentIds,
    String? activeDocumentId,
    bool clearActiveDocumentId = false,
  }) {
    return LibraryState(
      folders: folders ?? this.folders,
      documents: documents ?? this.documents,
      totalDocumentCount: totalDocumentCount ?? this.totalDocumentCount,
      selectedFolderId: clearSelectedFolderId
          ? null
          : (selectedFolderId ?? this.selectedFolderId),
      searchQuery: searchQuery ?? this.searchQuery,
      sortOrder: sortOrder ?? this.sortOrder,
      isGridView: isGridView ?? this.isGridView,
      selectedDocumentIds: selectedDocumentIds ?? this.selectedDocumentIds,
      activeDocumentId: clearActiveDocumentId
          ? null
          : (activeDocumentId ?? this.activeDocumentId),
    );
  }
}

/// Riverpod controller managing library folders, documents, normalized EN/UR
/// search, sorting, and multi-select batch actions.
class LibraryController extends AsyncNotifier<LibraryState> {
  static const Uuid _uuid = Uuid();

  LibraryState get _current => ref.mounted
      ? (state.asData?.value ?? const LibraryState())
      : const LibraryState();

  @override
  FutureOr<LibraryState> build() {
    ref.watch(libraryRepositoryProvider);
    return _fetchState(const LibraryState());
  }

  Future<LibraryState> _fetchState(LibraryState base) async {
    if (!ref.mounted) return base;
    final repo = ref.read(libraryRepositoryProvider);
    final folders = await repo.listFolders();
    if (!ref.mounted) return base;
    final folderDocs = await repo.listDocuments(
      folderId: base.selectedFolderId,
      sortOrder: base.sortOrder,
    );
    if (!ref.mounted) return base;

    final int totalCount;
    if (base.selectedFolderId == null) {
      totalCount = folderDocs.length;
    } else {
      totalCount = (await repo.listDocuments()).length;
      if (!ref.mounted) return base;
    }

    final normQuery = normalizeForSearch(base.searchQuery).trim();
    final filteredDocs = normQuery.isEmpty
        ? folderDocs
        : folderDocs
              .where((doc) {
                final titleNorm = normalizeForSearch(doc.title);
                final ocrNorm = normalizeForSearch(doc.ocrTextCache);
                return titleNorm.contains(normQuery) ||
                    ocrNorm.contains(normQuery);
              })
              .toList(growable: false);

    final visibleIds = filteredDocs.map((d) => d.id).toSet();
    final prunedSelection = base.selectedDocumentIds
        .where(visibleIds.contains)
        .toSet();

    String? nextActiveId = base.activeDocumentId;
    if (nextActiveId == null || !visibleIds.contains(nextActiveId)) {
      nextActiveId = filteredDocs.isNotEmpty ? filteredDocs.first.id : null;
    }

    return base.copyWith(
      folders: folders,
      documents: filteredDocs,
      totalDocumentCount: totalCount,
      selectedDocumentIds: prunedSelection,
      activeDocumentId: nextActiveId,
      clearActiveDocumentId: nextActiveId == null,
    );
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final next = await _fetchState(_current);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }

  Future<void> selectFolder(String? folderId) async {
    if (!ref.mounted) return;
    final nextBase = _current.copyWith(
      selectedFolderId: folderId,
      clearSelectedFolderId: folderId == null,
      selectedDocumentIds: const {},
    );
    final next = await _fetchState(nextBase);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }

  Future<void> setSearchQuery(String query) async {
    if (!ref.mounted) return;
    final nextBase = _current.copyWith(searchQuery: query);
    final next = await _fetchState(nextBase);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }

  Future<void> setSortOrder(DocumentSortOrder sortOrder) async {
    if (!ref.mounted) return;
    final nextBase = _current.copyWith(sortOrder: sortOrder);
    final next = await _fetchState(nextBase);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }

  void toggleViewMode() {
    if (!ref.mounted) return;
    setGridView(!_current.isGridView);
  }

  void setGridView(bool isGrid) {
    if (!ref.mounted) return;
    final curr = state.asData?.value;
    if (curr == null) return;
    state = AsyncData(curr.copyWith(isGridView: isGrid));
  }

  void setActiveDocument(String? documentId) {
    if (!ref.mounted) return;
    final curr = state.asData?.value;
    if (curr == null) return;
    state = AsyncData(
      curr.copyWith(
        activeDocumentId: documentId,
        clearActiveDocumentId: documentId == null,
      ),
    );
  }

  void toggleDocumentSelection(String documentId) {
    if (!ref.mounted) return;
    final curr = state.asData?.value;
    if (curr == null) return;
    final next = Set<String>.from(curr.selectedDocumentIds);
    if (!next.add(documentId)) {
      next.remove(documentId);
    }
    state = AsyncData(curr.copyWith(selectedDocumentIds: next));
  }

  void selectAllVisible() {
    if (!ref.mounted) return;
    final curr = state.asData?.value;
    if (curr == null) return;
    state = AsyncData(
      curr.copyWith(
        selectedDocumentIds: curr.documents.map((d) => d.id).toSet(),
      ),
    );
  }

  void clearSelection() {
    if (!ref.mounted) return;
    final curr = state.asData?.value;
    if (curr == null) return;
    state = AsyncData(curr.copyWith(selectedDocumentIds: const {}));
  }

  Future<Folder> createFolder(String name, {int colorHex = 0xFF0B6B63}) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError('Folder name cannot be empty');
    }
    final now = DateTime.now();
    final folder = Folder(
      id: _uuid.v4(),
      name: trimmed,
      colorHex: colorHex,
      createdAt: now,
      updatedAt: now,
    );
    await ref.read(libraryRepositoryProvider).createFolder(folder);
    if (!ref.mounted) return folder;
    await refresh();
    return folder;
  }

  Future<void> renameFolder(String folderId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || !ref.mounted) return;
    await ref.read(libraryRepositoryProvider).renameFolder(folderId, trimmed);
    if (!ref.mounted) return;
    await refresh();
  }

  Future<void> deleteFolder(String folderId) async {
    if (!ref.mounted) return;
    await ref.read(libraryRepositoryProvider).deleteFolder(folderId);
    if (!ref.mounted) return;
    final curr = _current;
    final cleared = curr.selectedFolderId == folderId
        ? curr.copyWith(clearSelectedFolderId: true)
        : curr;
    final next = await _fetchState(cleared);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }

  Future<void> renameDocument(String documentId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty || !ref.mounted) return;
    await ref
        .read(libraryRepositoryProvider)
        .renameDocument(documentId, trimmed);
    if (!ref.mounted) return;
    await refresh();
  }

  Future<void> moveDocument(String documentId, String? folderId) async {
    if (!ref.mounted) return;
    await ref
        .read(libraryRepositoryProvider)
        .moveDocumentToFolder(documentId, folderId);
    if (!ref.mounted) return;
    await refresh();
  }

  Future<void> deleteDocument(String documentId) async {
    if (!ref.mounted) return;
    await ref.read(libraryRepositoryProvider).deleteDocument(documentId);
    if (!ref.mounted) return;
    await refresh();
  }

  Future<void> deleteSelectedDocuments() async {
    if (!ref.mounted) return;
    final ids = _current.selectedDocumentIds.toList(growable: false);
    if (ids.isEmpty) return;
    final repo = ref.read(libraryRepositoryProvider);
    for (final id in ids) {
      await repo.deleteDocument(id);
      if (!ref.mounted) return;
    }
    final cleared = _current.copyWith(selectedDocumentIds: const {});
    final next = await _fetchState(cleared);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }
}

final libraryControllerProvider =
    AsyncNotifierProvider<LibraryController, LibraryState>(
      LibraryController.new,
    );
