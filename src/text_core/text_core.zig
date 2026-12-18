//! Compatibility facade for text primitives and editor document storage.

const primitives = @import("text_primitives");
pub const zenit_piece_tree = @import("zenit_piece_tree");

pub const utf8 = primitives.utf8;
pub const grapheme = primitives.grapheme;
pub const text_coordinate_corpus = @import("text_coordinate_corpus.zig");
pub const text_coordinates = primitives.text_coordinates;
pub const ByteOffset = primitives.ByteOffset;
pub const GraphemeIndex = primitives.GraphemeIndex;
pub const LineIndex = primitives.LineIndex;
pub const TextPosition = primitives.TextPosition;
pub const Affinity = primitives.Affinity;
pub const BoundaryBias = primitives.BoundaryBias;
pub const VisualLine = primitives.VisualLine;
pub const OwnedVisualLine = primitives.OwnedVisualLine;
pub const isWordSeparator = primitives.isWordSeparator;

pub const PieceTable = zenit_piece_tree.PieceTable;
pub const Piece = zenit_piece_tree.Piece;
pub const Source = zenit_piece_tree.Source;
pub const UndoStack = zenit_piece_tree.UndoStack;
pub const Operation = zenit_piece_tree.Operation;
pub const OpType = zenit_piece_tree.OpType;
pub const PieceTree = zenit_piece_tree.PieceTree;
pub const PieceTreeSnapshot = zenit_piece_tree.PieceTreeSnapshot;
pub const TreePiece = zenit_piece_tree.TreePiece;
pub const PieceSummary = zenit_piece_tree.PieceSummary;
pub const ChunkIterator = zenit_piece_tree.ChunkIterator;
pub const piece_stats = zenit_piece_tree.piece_stats;
pub const PieceTextStats = zenit_piece_tree.PieceTextStats;
pub const sum_tree = zenit_piece_tree.sum_tree;
pub const SumTree = zenit_piece_tree.SumTree;
pub const TextSumTree = zenit_piece_tree.TextSumTree;
pub const TextSummary = zenit_piece_tree.TextSummary;
pub const TextChunk = zenit_piece_tree.TextChunk;
pub const ByteDim = zenit_piece_tree.ByteDim;
pub const LineDim = zenit_piece_tree.LineDim;
pub const FenwickTree = zenit_piece_tree.FenwickTree;
pub const prepared_wrap_line = zenit_piece_tree.prepared_wrap_line;
pub const PreparedWrapLine = zenit_piece_tree.PreparedWrapLine;
pub const wrap_map = zenit_piece_tree.wrap_map;
pub const WrapMap = zenit_piece_tree.WrapMap;
pub const MeasureFn = zenit_piece_tree.MeasureFn;
pub const WrapEntry = zenit_piece_tree.WrapEntry;
pub const DisplayLineInfo = zenit_piece_tree.DisplayLineInfo;
pub const DisplayPoint = zenit_piece_tree.DisplayPoint;
pub const BufferLineRange = zenit_piece_tree.BufferLineRange;
pub const cursor = zenit_piece_tree.cursor;
pub const DocCursor = zenit_piece_tree.DocCursor;
pub const LineCol = zenit_piece_tree.LineCol;
pub const clock = zenit_piece_tree.clock;
pub const LocalClock = zenit_piece_tree.LocalClock;
pub const Global = zenit_piece_tree.Global;
pub const EditTimestamp = zenit_piece_tree.EditTimestamp;
pub const anchor = zenit_piece_tree.anchor;
pub const Anchor = zenit_piece_tree.Anchor;
pub const Bias = zenit_piece_tree.Bias;
pub const point = zenit_piece_tree.point;
pub const Point = zenit_piece_tree.Point;
pub const PointUtf16 = zenit_piece_tree.PointUtf16;
pub const OffsetUtf16 = zenit_piece_tree.OffsetUtf16;
pub const unclipped = zenit_piece_tree.unclipped;
pub const Unclipped = zenit_piece_tree.Unclipped;
pub const dimensions = zenit_piece_tree.dimensions;
pub const Clock = zenit_piece_tree.Clock;

test "facade shares the package types with direct imports" {
    const testing = @import("std").testing;
    _ = text_coordinate_corpus;
    try testing.expect(PieceTree == zenit_piece_tree.PieceTree);
    try testing.expect(VisualLine == primitives.text_coordinates.VisualLine);
    try testing.expectEqual(isWordSeparator, primitives.isWordSeparator);
}
