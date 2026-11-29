// recent_media.dart

import 'dart:typed_data';

import 'package:photo_manager/photo_manager.dart';

/// One thumbnail-ready photo or video from the device gallery.
class RecentMediaItem {
  const RecentMediaItem({
    required this.id,
    required this.isVideo,
    required this.mimeType,
    this.thumbnail,
    this.loadThumbnail,
    required this.loadBytes,
    required this.loadPath,
  });

  final String id;
  final bool isVideo;
  final String mimeType;
  final Uint8List? thumbnail;
  final Future<Uint8List> Function()? loadThumbnail;
  final Future<Uint8List> Function() loadBytes;
  final Future<String> Function() loadPath;

  RecentMediaItem copyWithThumbnail(Uint8List bytes) {
    return RecentMediaItem(
      id: id,
      isVideo: isVideo,
      mimeType: mimeType,
      thumbnail: bytes,
      loadThumbnail: loadThumbnail,
      loadBytes: loadBytes,
      loadPath: loadPath,
    );
  }
}

/// Isolated plugin calls so the sorting and mapping rules can be tested.
abstract class RecentMediaGateway {
  Future<PermissionState> requestPermission();

  Future<List<AssetEntity>> fetchAssets({required int page, required int count});

  Future<Uint8List?> thumbnail(AssetEntity asset);

  Future<String?> originalPath(AssetEntity asset);

  Future<Uint8List?> originalBytes(AssetEntity asset);
}

class PhotoManagerRecentMediaGateway implements RecentMediaGateway {
  static const _thumbnailSize = ThumbnailSize.square(220);

  @override
  Future<PermissionState> requestPermission() {
    return PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.common,
          mediaLocation: false,
        ),
      ),
    );
  }

  @override
  Future<List<AssetEntity>> fetchAssets({
    required int page,
    required int count,
  }) {
    return PhotoManager.getAssetListPaged(
      page: page,
      pageCount: count,
      type: RequestType.common,
    );
  }

  @override
  Future<Uint8List?> thumbnail(AssetEntity asset) {
    return asset.thumbnailDataWithSize(_thumbnailSize, quality: 85);
  }

  @override
  Future<String?> originalPath(AssetEntity asset) async {
    final file = await asset.originFile;
    return file?.path;
  }

  @override
  Future<Uint8List?> originalBytes(AssetEntity asset) => asset.originBytes;
}

/// Loads the newest gallery photos and videos for the composer attachment sheet.
class RecentMediaRepository {
  RecentMediaRepository({RecentMediaGateway? gateway})
      : _gateway = gateway ?? PhotoManagerRecentMediaGateway();

  static const defaultLimit = 90;

  final RecentMediaGateway _gateway;

  /// Fully resolved items. Kept for callers that need ready thumbnails.
  Future<List<RecentMediaItem>> load({
    int limit = defaultLimit,
    int page = 0,
  }) {
    return _load(page: page, limit: limit, resolveThumbnails: true);
  }

  /// Ordered gallery descriptors whose thumbnails load on demand. This is the
  /// fast path for opening the attachment panel without a visible delay.
  Future<List<RecentMediaItem>> loadPreview({
    int limit = defaultLimit,
    int page = 0,
  }) {
    return _load(page: page, limit: limit, resolveThumbnails: false);
  }

  Future<List<RecentMediaItem>> _load({
    required int page,
    required int limit,
    required bool resolveThumbnails,
  }) async {
    final permission = await _gateway.requestPermission();
    if (permission != PermissionState.authorized &&
        permission != PermissionState.limited) {
      return const <RecentMediaItem>[];
    }

    final assets = await _gateway.fetchAssets(page: page, count: limit);
    final media = assets.where(_isPhotoOrVideo).toList()
      ..sort((a, b) {
        final byDate = (b.createDateSecond ?? 0).compareTo(a.createDateSecond ?? 0);
        return byDate != 0 ? byDate : b.id.compareTo(a.id);
      });

    final items = <RecentMediaItem>[];
    for (final asset in media) {
      Uint8List? thumbnail;
      if (resolveThumbnails) {
        thumbnail = await _gateway.thumbnail(asset);
        if (thumbnail == null) continue;
      }

      items.add(
        RecentMediaItem(
          id: asset.id,
          isVideo: asset.type == AssetType.video,
          mimeType: asset.mimeType ?? '',
          thumbnail: thumbnail,
          loadThumbnail: resolveThumbnails
              ? null
              : () async {
                  final bytes = await _gateway.thumbnail(asset);
                  if (bytes == null) throw StateError('Media is no longer available');
                  return bytes;
                },
          loadBytes: () async {
            final bytes = await _gateway.originalBytes(asset);
            if (bytes == null) throw StateError('Media is no longer available');
            return bytes;
          },
          loadPath: () async {
            final path = await _gateway.originalPath(asset);
            if (path == null) throw StateError('Media is no longer available');
            return path;
          },
        ),
      );
    }
    return items;
  }

  static bool _isPhotoOrVideo(AssetEntity asset) {
    return asset.type == AssetType.image || asset.type == AssetType.video;
  }
}
