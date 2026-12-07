#include "../FilmScanEngine/Sources/CLibRawShim/XTransStageSplit.h"

#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

constexpr int Tile = 512;
constexpr int Red = 0, Green = 1, Blue = 2;

// The X-Trans layout LibRaw reports for the corpus frames. Crops shift its
// phase, so every one of the 36 phases is checked.
const char standardLayout[6][6] = {
    {Green, Green, Red, Green, Green, Blue},
    {Green, Green, Blue, Green, Green, Red},
    {Blue, Red, Green, Red, Blue, Green},
    {Green, Green, Blue, Green, Green, Red},
    {Green, Green, Red, Green, Green, Blue},
    {Red, Blue, Green, Blue, Red, Green},
};

struct HexMap {
    short allhex[3][3][2][8];
    int sgrow = 0;
    int sgcol = 0;
};

// LibRaw 0.21.4's hexagon map, as XTransDemosaicBody.inc builds it.
HexMap mapHexagons(const char (&xtrans)[6][6], int width) {
    static const short orth[12] = {1, 0, 0, 1, -1, 0, 0, -1, 1, 0, 0, 1},
                       patt[2][16] = {{0, 1, 0, -1, 2, 0, -1, 0, 1, 1, 1, -1, 0, 0, 0, 0},
                                      {0, 1, 0, -2, 1, 0, -2, 0, 1, 1, -2, -2, 1, -1, -1, 1}};
    auto fcol = [&](int row, int col) { return xtrans[(row + 6) % 6][(col + 6) % 6]; };
    HexMap map;
    for (auto &row : map.allhex)
        for (auto &col : row)
            for (auto &kind : col)
                for (short &offset : kind) offset = 32700;
    for (int row = 0; row < 3; row++)
        for (int col = 0; col < 3; col++)
            for (int ng = 0, d = 0; d < 10; d += 2) {
                const int g = fcol(row, col) == 1;
                if (fcol(row + orth[d], col + orth[d + 2]) == 1) ng = 0;
                else ng++;
                if (ng == 4) {
                    map.sgrow = row;
                    map.sgcol = col;
                }
                if (ng == g + 1)
                    for (int c = 0; c < 8; c++) {
                        const int v = orth[d] * patt[g][c * 2] + orth[d + 1] * patt[g][c * 2 + 1];
                        const int h = orth[d + 2] * patt[g][c * 2] + orth[d + 3] * patt[g][c * 2 + 1];
                        map.allhex[row][col][0][c ^ (g * 2 & d)] = h + v * width;
                        map.allhex[row][col][1][c ^ (g * 2 & d)] = h + v * Tile;
                    }
            }
    return map;
}

bool independent(const char (&xtrans)[6][6], const HexMap &map, fsc_xtrans_split_stage stage) {
    return fsc_xtrans_rows_independent<Tile>(xtrans, map.allhex, map.sgrow, map.sgcol, stage);
}

void checkOffsetDecoding() {
    for (int rows = -4; rows <= 4; ++rows) {
        for (int cols = -Tile / 2 + 1; cols < Tile / 2; ++cols) {
            const int offset = rows * Tile + cols;
            assert(fsc_xtrans_split_detail::offsetRows<Tile>(offset) == rows);
        }
    }
}

void checkEveryPhaseSplitsByRows() {
    for (int shiftRow = 0; shiftRow < 6; ++shiftRow) {
        for (int shiftCol = 0; shiftCol < 6; ++shiftCol) {
            char xtrans[6][6];
            for (int row = 0; row < 6; ++row)
                for (int col = 0; col < 6; ++col)
                    xtrans[row][col] = standardLayout[(row + shiftRow) % 6][(col + shiftCol) % 6];
            const HexMap map = mapHexagons(xtrans, 7752);
            // The demosaic rejects a layout with unmapped offsets; every
            // phase of this one maps them all within two rows and columns.
            for (auto &row : map.allhex)
                for (auto &col : row)
                    for (short offset : col[1]) {
                        const int rows = fsc_xtrans_split_detail::offsetRows<Tile>(offset);
                        assert(rows >= -2 && rows <= 2);
                        assert(std::abs(offset - rows * Tile) <= 2);
                    }
            assert(independent(xtrans, map, FSC_XTRANS_RECALCULATED_GREEN));
            assert(independent(xtrans, map, FSC_XTRANS_RED_BLUE));
            assert(independent(xtrans, map, FSC_XTRANS_GREEN_BLOCKS));
        }
    }
}

// Each crafted layout or map adds one read of another row's same-stage write.
void checkCrossRowReadsAreFound() {
    const HexMap standard = mapHexagons(standardLayout, 7752);
    assert(standard.sgrow == 2 && standard.sgcol == 2);

    // Red at (0, 2) reads red/blue one row away; make (1, 2) red too.
    char sameColorBelow[6][6];
    std::memcpy(sameColorBelow, standardLayout, sizeof sameColorBelow);
    sameColorBelow[1][2] = Red;
    assert(!independent(sameColorBelow, standard, FSC_XTRANS_RED_BLUE));

    // A 2x2 green block pixel at (0, 0) reading the block pixel below it.
    HexMap blockBelow = standard;
    blockBelow.allhex[0][0][1][0] = Tile;
    assert(!independent(standardLayout, blockBelow, FSC_XTRANS_GREEN_BLOCKS));

    // Red at (0, 2) reading green three rows down, where blue writes green
    // on the same plane.
    HexMap greenBelow = standard;
    greenBelow.allhex[0][2][1][3] = 3 * Tile;
    assert(!independent(standardLayout, greenBelow, FSC_XTRANS_RECALCULATED_GREEN));

    // Same-row reads never block bands.
    HexMap sameRow = standard;
    sameRow.allhex[0][0][1][0] = 1;
    sameRow.allhex[0][2][1][3] = -2;
    assert(independent(standardLayout, sameRow, FSC_XTRANS_GREEN_BLOCKS));
    assert(independent(standardLayout, sameRow, FSC_XTRANS_RECALCULATED_GREEN));
}

} // namespace

int main() {
    checkOffsetDecoding();
    checkEveryPhaseSplitsByRows();
    checkCrossRowReadsAreFound();
    std::puts("X-Trans stage split tests passed");
    return 0;
}
