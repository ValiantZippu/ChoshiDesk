/// KVM hub arrangement models shared by the desktop canvas and the control
/// block sent over the express lane.
library;

enum FocusMode {
  local,
  remote,
  hybrid;

  String get id => name;
}

class DisplayNode {
  const DisplayNode({
    required this.id,
    required this.pos,
    required this.size,
    required this.name,
  });

  final int id;
  final (int, int) pos;
  final (int, int) size;
  final String name;

  DisplayNode copyWith({(int, int)? pos, (int, int)? size, String? name}) {
    return DisplayNode(
      id: id,
      pos: pos ?? this.pos,
      size: size ?? this.size,
      name: name ?? this.name,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'x': pos.$1,
        'y': pos.$2,
        'width': size.$1,
        'height': size.$2,
        'name': name,
      };

  factory DisplayNode.fromJson(Map<String, dynamic> json) {
    return DisplayNode(
      id: (json['id'] as num?)?.toInt() ?? 0,
      pos: (
        (json['x'] as num?)?.toInt() ?? 0,
        (json['y'] as num?)?.toInt() ?? 0,
      ),
      size: (
        (json['width'] as num?)?.toInt() ?? 2560,
        (json['height'] as num?)?.toInt() ?? 1600,
      ),
      name: json['name'] as String? ?? 'Display',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DisplayNode &&
      other.id == id &&
      other.pos == pos &&
      other.size == size &&
      other.name == name;

  @override
  int get hashCode => Object.hash(id, pos, size, name);
}

class DisplayArrangement {
  DisplayArrangement({
    required this.displays,
    required this.canvasWidth,
    required this.canvasHeight,
  });

  final List<DisplayNode> displays;
  int canvasWidth;
  int canvasHeight;

  factory DisplayArrangement.defaultArrangement() {
    return DisplayArrangement(
      displays: const <DisplayNode>[
        DisplayNode(
          id: 0,
          pos: (0, 0),
          size: (2560, 1600),
          name: 'Tablet',
        ),
      ],
      canvasWidth: 2560,
      canvasHeight: 1600,
    );
  }

  DisplayArrangement copyWith({
    List<DisplayNode>? displays,
    int? canvasWidth,
    int? canvasHeight,
  }) {
    return DisplayArrangement(
      displays: displays ?? List<DisplayNode>.from(this.displays),
      canvasWidth: canvasWidth ?? this.canvasWidth,
      canvasHeight: canvasHeight ?? this.canvasHeight,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'canvas_width': canvasWidth,
        'canvas_height': canvasHeight,
        'displays': displays.map((display) => display.toJson()).toList(),
      };

  factory DisplayArrangement.fromJson(Map<String, dynamic> json) {
    final raw = json['displays'];
    final parsed = raw is List
        ? raw
            .whereType<Map>()
            .map((entry) =>
                DisplayNode.fromJson(Map<String, dynamic>.from(entry)))
            .toList()
        : <DisplayNode>[];
    return DisplayArrangement(
      displays: parsed.isEmpty
          ? DisplayArrangement.defaultArrangement().displays
          : parsed,
      canvasWidth: (json['canvas_width'] as num?)?.toInt() ?? 2560,
      canvasHeight: (json['canvas_height'] as num?)?.toInt() ?? 1600,
    );
  }
}

class CursorPosition {
  const CursorPosition({required this.x, required this.y});

  final int x;
  final int y;

  Map<String, dynamic> toJson() => <String, dynamic>{'x': x, 'y': y};

  factory CursorPosition.fromJson(Map<String, dynamic> json) {
    return CursorPosition(
      x: (json['x'] as num?)?.toInt() ?? 0,
      y: (json['y'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CursorPosition && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}
