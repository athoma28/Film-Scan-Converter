#ifndef FSC_XTRANS_STAGE_SPLIT_H
#define FSC_XTRANS_STAGE_SPLIT_H

// The three-pass X-Trans tile stages read neighboring samples of the tile
// planes they write. Splitting one stage across concurrent jobs keeps the
// serial result only when no job reads a sample another job of that stage
// writes. Every pixel writes only its own row, so concurrent row bands are
// exact when no row reads another row's write from the same stage; otherwise
// the stage must run whole, one tile per job.
//
// The checks follow each stage's reads and writes over the frame's 6x6 CFA
// period, using the tile-unit hexagon offsets (allhex[..][..][1]) the stages
// use. Solitary-green interpolation needs no check: it writes only one pixel
// in each 3x3 lattice cell and reads at most two pixels away. Within a band,
// rows keep their serial order, so same-row reads are unaffected.
enum fsc_xtrans_split_stage {
    FSC_XTRANS_RECALCULATED_GREEN,
    FSC_XTRANS_RED_BLUE,
    FSC_XTRANS_GREEN_BLOCKS,
};

namespace fsc_xtrans_split_detail {

inline int modulo(int value, int period) {
    return ((value % period) + period) % period;
}

inline int color(const char (&xtrans)[6][6], int row, int col) {
    return xtrans[modulo(row, 6)][modulo(col, 6)];
}

// A tile offset is rows * Tile + cols with |cols| < Tile / 2.
template <int Tile>
inline int offsetRows(int offset) {
    return (offset >= 0 ? offset + Tile / 2 : offset - Tile / 2) / Tile;
}

} // namespace fsc_xtrans_split_detail

template <int Tile>
inline bool fsc_xtrans_rows_independent(
    const char (&xtrans)[6][6],
    const short (&allhex)[3][3][2][8],
    int sgrow,
    int sgcol,
    fsc_xtrans_split_stage stage
) {
    using fsc_xtrans_split_detail::color;
    using fsc_xtrans_split_detail::modulo;
    using fsc_xtrans_split_detail::offsetRows;
    // Any 6x6 window covers the CFA and hexagon periods.
    for (int row = 12; row < 18; ++row) {
        for (int col = 12; col < 18; ++col) {
            const int center = color(xtrans, row, col);
            const short *hex = allhex[row % 3][col % 3][1];
            switch (stage) {
            case FSC_XTRANS_RECALCULATED_GREEN:
                // A non-green pixel writes green on plane (d - 2) ^ k for
                // d = 3...5, reading green at -2 * hex[d] and hex[d] there.
                if (center == 1) break;
                for (int d = 3; d < 6; ++d) {
                    const int plane = (d - 2) ^ !modulo(row - sgrow, 3);
                    const int offsets[2] = {-2 * hex[d], hex[d]};
                    for (int offset : offsets) {
                        const int rows = offsetRows<Tile>(offset);
                        if (rows == 0) continue;
                        const int neighborRow = row + rows;
                        const int neighborCol = col + offset - rows * Tile;
                        if (color(xtrans, neighborRow, neighborCol) == 1) continue;
                        for (int written = 3; written < 6; ++written) {
                            if (((written - 2) ^ !modulo(neighborRow - sgrow, 3)) == plane) {
                                return false;
                            }
                        }
                    }
                }
                break;
            case FSC_XTRANS_RED_BLUE: {
                // A red or blue pixel writes the other of the two, reading
                // that channel at +/-c and +/-h on each plane.
                if (center == 1) break;
                const int c = modulo(row - sgrow, 3) ? Tile : 1;
                const int h = 3 * (c ^ Tile ^ 1);
                const int offsets[4] = {c, -c, h, -h};
                for (int offset : offsets) {
                    const int rows = offsetRows<Tile>(offset);
                    if (rows != 0
                        && color(xtrans, row + rows, col + offset - rows * Tile) == center) {
                        return false;
                    }
                }
                break;
            }
            case FSC_XTRANS_GREEN_BLOCKS:
                // A 2x2 green-block pixel writes red and blue, reading them
                // at hex[d] and hex[d + 1] on plane d / 2.
                if (!(modulo(row - sgrow, 3) && modulo(col - sgcol, 3))) break;
                for (int d = 0; d < 8; ++d) {
                    const int rows = offsetRows<Tile>(hex[d]);
                    if (rows == 0) continue;
                    const int neighborCol = col + hex[d] - rows * Tile;
                    if (modulo(row + rows - sgrow, 3) && modulo(neighborCol - sgcol, 3)) {
                        return false;
                    }
                }
                break;
            }
        }
    }
    return true;
}

#endif
