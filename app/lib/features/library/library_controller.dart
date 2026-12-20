import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_repository.dart';
import '../../core/storage/vault_storage.dart';
import '../reader/pdf_search_service.dart';

/// Immutable UI state for the ScanIt document library.
@immutable
class LibraryState {
  const LibraryState({
    this.folders = const [],
    this.documents = const [],
    this.allDocuments = const [],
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

  /// Every document in the library (ignores folder + search filters),
  /// ordered by [sortOrder].
  final List<ScanDocument> allDocuments;
  final int totalDocumentCount;
  final String? selectedFolderId;
  final String searchQuery;
  final DocumentSortOrder sortOrder;
  final bool isGridView;
  final Set<String> selectedDocumentIds;
  final String? activeDocumentId;

  bool get isSelectionMode => selectedDocumentIds.isNotEmpty;

  /// Documents inside [folderId] (from [allDocuments]).
  List<ScanDocument> documentsInFolder(String folderId) =>
      allDocuments.where((d) => d.folderId == folderId).toList(growable: false);

  /// Number of documents per folder id.
  Map<String, int> get folderDocumentCounts {
    final counts = <String, int>{};
    for (final d in allDocuments) {
      final id = d.folderId;
      if (id != null) counts[id] = (counts[id] ?? 0) + 1;
    }
    return counts;
  }

  /// Total bytes of all documents.
  int get totalBytes => allDocuments.fold(0, (sum, d) => sum + d.byteSize);

  Folder? folderById(String? id) {
    if (id == null) return null;
    for (final f in folders) {
      if (f.id == id) return f;
    }
    return null;
  }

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
    List<ScanDocument>? allDocuments,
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
      allDocuments: allDocuments ?? this.allDocuments,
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
    final allDocs = await repo.listDocuments(sortOrder: base.sortOrder);
    if (!ref.mounted) return base;
    final folderDocs = base.selectedFolderId == null
        ? allDocs
        : allDocs
              .where((d) => d.folderId == base.selectedFolderId)
              .toList(growable: false);
    final totalCount = allDocs.length;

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
      allDocuments: allDocs,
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

  /// Replaces the current multi-selection.
  void selectDocuments(Set<String> documentIds) {
    if (!ref.mounted) return;
    final curr = state.asData?.value;
    if (curr == null) return;
    state = AsyncData(curr.copyWith(selectedDocumentIds: documentIds));
  }

  /// Moves several documents into [folderId] (null = no folder).
  Future<void> moveDocuments(
    Iterable<String> documentIds,
    String? folderId,
  ) async {
    if (!ref.mounted) return;
    final repo = ref.read(libraryRepositoryProvider);
    for (final id in documentIds) {
      await repo.moveDocumentToFolder(id, folderId);
      if (!ref.mounted) return;
    }
    final cleared = _current.copyWith(selectedDocumentIds: const {});
    final next = await _fetchState(cleared);
    if (!ref.mounted) return;
    state = AsyncData(next);
  }

  /// Changes a folder colour. The repository has no update-folder API, so the
  /// row is re-inserted (REPLACE) and member documents are restored verbatim
  /// (the foreign key would otherwise null their folder id).
  Future<void> setFolderColor(String folderId, int colorHex) async {
    if (!ref.mounted) return;
    final repo = ref.read(libraryRepositoryProvider);
    Folder? folder;
    for (final f in await repo.listFolders()) {
      if (f.id == folderId) folder = f;
    }
    if (folder == null || folder.colorHex == colorHex) return;
    final members = await repo.listDocuments(folderId: folderId);
    await repo.createFolder(
      folder.copyWith(colorHex: colorHex, updatedAt: DateTime.now()),
    );
    for (final doc in members) {
      final current = await repo.getDocument(doc.id);
      if (current != null && current.folderId != folderId) {
        await repo.updateDocument(current.copyWith(folderId: folderId));
      }
    }
    if (!ref.mounted) return;
    await refresh();
  }

  /// Creates an independent copy of a document (pages, images, PDF, OCR).
  Future<ScanDocument?> duplicateDocument(String documentId) async {
    if (!ref.mounted) return null;
    final repo = ref.read(libraryRepositoryProvider);
    final vault = ref.read(vaultStorageProvider);
    final source = await repo.getDocument(documentId);
    if (source == null) return null;
    final pages = await repo.getPagesForDocument(documentId);
    final newId = _uuid.v4();
    final copied = <String, String>{};

    Future<String> copyRel(String rel, String destRel) async {
      if (rel.isEmpty) return rel;
      final existing = copied[rel];
      if (existing != null) return existing;
      try {
        final file = await vault.resolveFile(rel);
        if (!file.existsSync()) return rel;
        await vault.copyFileAtomic(file.path, destRel);
        copied[rel] = destRel;
        return destRel;
      } catch (_) {
        return rel;
      }
    }

    final newPages = <ScanPage>[];
    for (final page in pages) {
      final pageId = _uuid.v4();
      final original = await copyRel(
        page.originalRelPath,
        vault.originalPageRelPath(newId, pageId),
      );
      final processed = await copyRel(
        page.processedRelPath,
        vault.processedPageRelPath(newId, pageId),
      );
      final thumb = await copyRel(
        page.thumbnailRelPath,
        vault.pageThumbnailRelPath(newId, pageId),
      );
      final ocrRel = page.ocrJsonRelPath;
      final ocr = ocrRel == null || ocrRel.isEmpty
          ? ocrRel
          : await copyRel(ocrRel, vault.pageOcrJsonRelPath(newId, pageId));
      newPages.add(
        page.copyWith(
          id: pageId,
          documentId: newId,
          originalRelPath: original,
          processedRelPath: processed,
          thumbnailRelPath: thumb,
          ocrJsonRelPath: ocr,
        ),
      );
    }

    String? pdfRel = source.importedPdfRelPath;
    if (pdfRel != null && pdfRel.isNotEmpty) {
      final ext = pdfRel.contains('.') ? pdfRel.split('.').last : 'pdf';
      final dest = ext == 'pdf'
          ? vault.importedPdfRelPath(newId)
          : 'docs/$newId/source.$ext';
      pdfRel = await copyRel(pdfRel, dest);
    }
    String? thumbRel = source.thumbnailRelPath;
    if (thumbRel != null && thumbRel.isNotEmpty) {
      thumbRel = await copyRel(thumbRel, vault.documentThumbnailRelPath(newId));
    }

    final now = DateTime.now();
    final copy = source.copyWith(
      id: newId,
      title: '${source.title} (copy)',
      importedPdfRelPath: pdfRel,
      thumbnailRelPath: thumbRel,
      createdAt: now,
      updatedAt: now,
    );
    await repo.insertDocumentWithPages(copy, newPages);
    if (!ref.mounted) return copy;
    await refresh();
    return copy;
  }
}

final libraryControllerProvider =
    AsyncNotifierProvider<LibraryController, LibraryState>(
      LibraryController.new,
    );
