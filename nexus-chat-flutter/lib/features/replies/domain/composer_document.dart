import 'message_reference.dart';
import 'value_equality.dart';

sealed class ComposerBlock {
  const ComposerBlock();

  String get type;
  Map<String, dynamic> toJson();

  factory ComposerBlock.fromJson(Map<String, dynamic> json) {
    return switch (json['type']?.toString()) {
      'text' => ComposerTextBlock.fromJson(json),
      'quote' => ComposerQuoteBlock.fromJson(json),
      final type => throw FormatException('Unsupported composer block: $type'),
    };
  }
}

final class ComposerTextBlock extends ComposerBlock {
  ComposerTextBlock({required this.text});

  factory ComposerTextBlock.plain(String text) =>
      ComposerTextBlock(text: CodableAttributedText.plain(text));

  final CodableAttributedText text;

  @override
  String get type => 'text';

  bool get isEmpty => text.plainText.isEmpty;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type,
    'text': text.toJson(),
  };

  factory ComposerTextBlock.fromJson(Map<String, dynamic> json) {
    final rawText = json['text'];
    if (rawText is String) return ComposerTextBlock.plain(rawText);
    if (rawText is! Map) {
      throw const FormatException('Text block requires text payload');
    }
    return ComposerTextBlock(
      text: CodableAttributedText.fromJson(Map<String, dynamic>.from(rawText)),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ComposerTextBlock && text == other.text;

  @override
  int get hashCode => Object.hash(type, text);
}

final class ComposerQuoteBlock extends ComposerBlock {
  const ComposerQuoteBlock({required this.reference});

  final MessageReference reference;

  @override
  String get type => 'quote';

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
    'type': type,
    'reference': reference.toJson(),
  };

  factory ComposerQuoteBlock.fromJson(Map<String, dynamic> json) {
    final rawReference = json['reference'];
    if (rawReference is! Map) {
      throw const FormatException('Quote block requires reference payload');
    }
    return ComposerQuoteBlock(
      reference: MessageReference.fromJson(
        Map<String, dynamic>.from(rawReference),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ComposerQuoteBlock && reference == other.reference;

  @override
  int get hashCode => Object.hash(type, reference);
}

class ComposerDocument {
  ComposerDocument({List<ComposerBlock> blocks = const <ComposerBlock>[]})
    : blocks = List<ComposerBlock>.unmodifiable(blocks);

  factory ComposerDocument.plain(String text) => ComposerDocument(
    blocks: text.isEmpty
        ? const <ComposerBlock>[]
        : <ComposerBlock>[ComposerTextBlock.plain(text)],
  );

  final List<ComposerBlock> blocks;

  bool get isEmpty =>
      blocks.every((block) => block is ComposerTextBlock && block.isEmpty);

  List<MessageReference> get references => blocks
      .whereType<ComposerQuoteBlock>()
      .map((block) => block.reference)
      .toList(growable: false);

  String get plainText => blocks
      .whereType<ComposerTextBlock>()
      .map((block) => block.text.plainText)
      .join();

  ComposerDocument append(ComposerBlock block) =>
      ComposerDocument(blocks: <ComposerBlock>[...blocks, block]);

  ComposerDocument removeAt(int index) {
    RangeError.checkValidIndex(index, blocks, 'index');
    return ComposerDocument(
      blocks: <ComposerBlock>[...blocks.take(index), ...blocks.skip(index + 1)],
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'blocks': blocks.map((block) => block.toJson()).toList(),
  };

  factory ComposerDocument.fromJson(Map<String, dynamic> json) {
    final rawBlocks = json['blocks'];
    if (rawBlocks is! List) {
      throw const FormatException('Composer document requires blocks');
    }
    return ComposerDocument(
      blocks: rawBlocks
          .whereType<Map>()
          .map(
            (block) => ComposerBlock.fromJson(Map<String, dynamic>.from(block)),
          )
          .toList(growable: false),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ComposerDocument && orderedListEquals(blocks, other.blocks);

  @override
  int get hashCode => Object.hashAll(blocks);
}
