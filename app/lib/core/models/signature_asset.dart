import 'package:flutter/foundation.dart';

/// Saved user signature stored locally in the vault.
@immutable
class SignatureAsset {
  const SignatureAsset({
    required this.id,
    required this.name,
    required this.imageRelPath,
    required this.createdAt,
  });

  factory SignatureAsset.fromJson(Map<String, dynamic> json) {
    return SignatureAsset(
      id: json['id'] as String,
      name: json['name'] as String,
      imageRelPath: json['imageRelPath'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(json['createdAt'] as int),
    );
  }

  final String id;
  final String name;
  final String imageRelPath;
  final DateTime createdAt;

  SignatureAsset copyWith({
    String? id,
    String? name,
    String? imageRelPath,
    DateTime? createdAt,
  }) {
    return SignatureAsset(
      id: id ?? this.id,
      name: name ?? this.name,
      imageRelPath: imageRelPath ?? this.imageRelPath,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'imageRelPath': imageRelPath,
    'createdAt': createdAt.millisecondsSinceEpoch,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SignatureAsset &&
          id == other.id &&
          name == other.name &&
          imageRelPath == other.imageRelPath &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(id, name, imageRelPath, createdAt);
}
