import 'dart:async';
import 'dart:typed_data';

import 'package:chatme/services/recent_media.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRecentMediaGateway implements RecentMediaGateway {
  _FakeRecentMediaGateway({
    this.permission = PermissionState.authorized,
    this.assets = const <AssetEntity>[],
    this.thumbnails = const <String, Uint8List>{},
  });

  final PermissionState permission;
  final List<AssetEntity> assets;
  final Map<String, Uint8List> thumbnails;

  int? requestedPage;
  int? requestedCount;
  Future<Uint8List?> Function(AssetEntity asset)? thumbnailOverride;

  @override
  Future<PermissionState> requestPermission() async => permission;

  @override
  Future<List<AssetEntity>> fetchAssets({
    required int page,
    required int count,
  }) async {
    requestedPage = page;
    requestedCount = count;
    return assets.skip(page * count).take(count).toList();
  }

  @override
  Future<Uint8List?> thumbnail(AssetEntity asset) =>
      thumbnailOverride?.call(asset) ?? Future.value(thumbnails[asset.id]);

  @override
  Future<String?> originalPath(AssetEntity asset) async => '/media/${asset.id}';

  @override
  Future<Uint8List?> originalBytes(AssetEntity asset) async =>
      Uint8List.fromList(const [7, 8, 9]);
}

AssetEntity _asset(
  String id, {
  required AssetType type,
  required int createdAt,
  String? mimeType,
}) {
  return AssetEntity(
    id: id,
    typeInt: type.index,
    width: 100,
    height: 100,
    createDateSecond: createdAt,
    mimeType: mimeType,
  );
}

void main() {
  test('load returns images and videos newest first', () async {
    final gateway = _FakeRecentMediaGateway(
      assets: <AssetEntity>[
        _asset('old-image', type: AssetType.image, createdAt: 100),
        _asset('new-video', type: AssetType.video, createdAt: 300, mimeType: 'video/mp4'),
        _asset('mid-image', type: AssetType.image, createdAt: 200),
        _asset('audio', type: AssetType.audio, createdAt: 400),
      ],
      thumbnails: <String, Uint8List>{
        'old-image': Uint8List.fromList(const [1]),
        'new-video': Uint8List.fromList(const [2]),
        'mid-image': Uint8List.fromList(const [3]),
        'audio': Uint8List.fromList(const [4]),
      },
    );

    final items = await RecentMediaRepository(gateway: gateway).load(limit: 10);

    expect(items.map((item) => item.id), <String>['new-video', 'mid-image', 'old-image']);
    expect(items.first.isVideo, isTrue);
    expect(items.first.mimeType, 'video/mp4');
    expect(gateway.requestedCount, 10);
    expect(gateway.requestedPage, 0);
  });

  test('loadPreview fetches the requested page', () async {
    final gateway = _FakeRecentMediaGateway(
      assets: <AssetEntity>[
        _asset('new-image', type: AssetType.image, createdAt: 300),
        _asset('mid-image', type: AssetType.image, createdAt: 200),
        _asset('old-image', type: AssetType.image, createdAt: 100),
      ],
    );

    final items = await RecentMediaRepository(gateway: gateway)
        .loadPreview(page: 1, limit: 2);

    expect(items.map((item) => item.id), <String>['old-image']);
    expect(gateway.requestedPage, 1);
    expect(gateway.requestedCount, 2);
  });

  test('load returns no media when gallery access is denied', () async {
    final gateway = _FakeRecentMediaGateway(
      permission: PermissionState.denied,
      assets: <AssetEntity>[
        _asset('image', type: AssetType.image, createdAt: 100),
      ],
      thumbnails: <String, Uint8List>{
        'image': Uint8List.fromList(const [1]),
      },
    );

    final items = await RecentMediaRepository(gateway: gateway).load();

    expect(items, isEmpty);
    expect(gateway.requestedCount, isNull);
  });

  test('loadPreview returns gallery items before thumbnails are ready', () async {
    final completer = Completer<Uint8List?>();
    final gateway = _FakeRecentMediaGateway(
      assets: <AssetEntity>[
        _asset('image', type: AssetType.image, createdAt: 100),
      ],
      thumbnails: <String, Uint8List>{
        'image': Uint8List.fromList(const [1]),
      },
    );
    gateway.thumbnailOverride = (asset) => completer.future;

    final repository = RecentMediaRepository(gateway: gateway);
    final items = await repository.loadPreview(limit: 10);

    expect(items.single.id, 'image');
    expect(items.single.thumbnail, isNull);
    expect(gateway.requestedCount, 10);

    completer.complete(Uint8List.fromList(const [1]));
    expect(await items.single.loadThumbnail!(), Uint8List.fromList(const [1]));
  });

  test('selected media resolves its original bytes and path', () async {
    final gateway = _FakeRecentMediaGateway(
      assets: <AssetEntity>[
        _asset('image', type: AssetType.image, createdAt: 100),
      ],
      thumbnails: <String, Uint8List>{
        'image': Uint8List.fromList(const [1]),
      },
    );
    final items = await RecentMediaRepository(gateway: gateway).load();

    expect(await items.single.loadPath(), '/media/image');
    expect(await items.single.loadBytes(), Uint8List.fromList(const [7, 8, 9]));
  });
}
