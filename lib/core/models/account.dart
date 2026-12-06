enum AccountType { xtream, m3u }

class Account {
  final int? id;
  final String name;
  final AccountType type;

  // Xtream Codes
  final String? serverUrl; // normalized: scheme://host[:port]
  final String? username;
  final String? password;

  // M3U
  final String? playlistUrl;
  final String? epgUrl;

  final DateTime createdAt;

  const Account({
    this.id,
    required this.name,
    required this.type,
    this.serverUrl,
    this.username,
    this.password,
    this.playlistUrl,
    this.epgUrl,
    required this.createdAt,
  });

  Account copyWith({int? id, String? name}) => Account(
        id: id ?? this.id,
        name: name ?? this.name,
        type: type,
        serverUrl: serverUrl,
        username: username,
        password: password,
        playlistUrl: playlistUrl,
        epgUrl: epgUrl,
        createdAt: createdAt,
      );

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'type': type.name,
        'server_url': serverUrl,
        'username': username,
        'password': password,
        'playlist_url': playlistUrl,
        'epg_url': epgUrl,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  static Account fromMap(Map<String, Object?> m) => Account(
        id: m['id'] as int?,
        name: m['name'] as String,
        type: AccountType.values.byName(m['type'] as String),
        serverUrl: m['server_url'] as String?,
        username: m['username'] as String?,
        password: m['password'] as String?,
        playlistUrl: m['playlist_url'] as String?,
        epgUrl: m['epg_url'] as String?,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(m['created_at'] as int),
      );
}
