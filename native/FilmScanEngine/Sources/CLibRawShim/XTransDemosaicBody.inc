/*
 * Adapted from LibRaw 0.21.4 src/demosaic/xtrans_demosaic.cpp.
 * Copyright 2019-2021 LibRaw LLC; incorporates dcraw work by Dave Coffin.
 * Licensed by LibRaw under LGPL-2.1-only or CDDL-1.0. Film Scan Converter
 * keeps the original pixel arithmetic and overlapping-tile dependence chain.
 * Neighboring tiles still complete in serial order. Tiles of one wavefront
 * diagonal may run concurrently with their own buffers, one stage at a time,
 * each stage split into row bands where no row reads another row's write.
 */

  int cstat[4] = {0, 0, 0, 0};
  int ndir;
  static const short orth[12] = {1, 0, 0, 1, -1, 0, 0, -1, 1, 0, 0, 1},
                     patt[2][16] = {{0, 1, 0, -1, 2, 0, -1, 0, 1, 1, 1, -1, 0,
                                     0, 0, 0},
                                    {0, 1, 0, -2, 1, 0, -2, 0, 1, 1, -2, -2, 1,
                                     -1, -1, 1}},
                     dir[4] = {1, LIBRAW_AHD_TILE, LIBRAW_AHD_TILE + 1,
                               LIBRAW_AHD_TILE - 1};
  short allhex[3][3][2][8];
  ushort sgrow = 0, sgcol = 0;

  if (width < LIBRAW_AHD_TILE || height < LIBRAW_AHD_TILE)
    throw LIBRAW_EXCEPTION_IO_CORRUPT; // too small image
                                       /* Check against right pattern */
  for (int row = 0; row < 6; row++)
    for (int col = 0; col < 6; col++)
      cstat[(unsigned)fcol(row, col)]++;

  if (cstat[0] < 6 || cstat[0] > 10 || cstat[1] < 16 || cstat[1] > 24 ||
      cstat[2] < 6 || cstat[2] > 10 || cstat[3])
    throw LIBRAW_EXCEPTION_IO_CORRUPT;

  // Init allhex table to unreasonable values
  for (int i = 0; i < 3; i++)
    for (int j = 0; j < 3; j++)
      for (int k = 0; k < 2; k++)
        for (int l = 0; l < 8; l++)
          allhex[i][j][k][l] = 32700;

  cielab(0, 0);
  ndir = 4 << int(passes > 1);

  int minv = 0, maxv = 0, minh = 0, maxh = 0;
  /* Map a green hexagon around each non-green pixel and vice versa:	*/
  for (int row = 0; row < 3; row++)
    for (int col = 0; col < 3; col++)
      for (int ng = 0, d = 0; d < 10; d += 2)
      {
        int g = fcol(row, col) == 1;
        if (fcol(row + orth[d], col + orth[d + 2]) == 1)
          ng = 0;
        else
          ng++;
        if (ng == 4)
        {
          sgrow = row;
          sgcol = col;
        }
        if (ng == g + 1)
        {
            int c;
            FORC(8)
            {
                int v = orth[d] * patt[g][c * 2] + orth[d + 1] * patt[g][c * 2 + 1];
                int h = orth[d + 2] * patt[g][c * 2] + orth[d + 3] * patt[g][c * 2 + 1];
                minv = MIN(v, minv);
                maxv = MAX(v, maxv);
                minh = MIN(v, minh);
                maxh = MAX(v, maxh);
                allhex[row][col][0][c ^ (g * 2 & d)] = h + v * width;
                allhex[row][col][1][c ^ (g * 2 & d)] = h + v * LIBRAW_AHD_TILE;
            }
        }
      }

  // Check allhex table initialization
  for (int i = 0; i < 3; i++)
    for (int j = 0; j < 3; j++)
      for (int k = 0; k < 2; k++)
        for (int l = 0; l < 8; l++)
          if (allhex[i][j][k][l] > maxh + maxv * width + 1 ||
              allhex[i][j][k][l] < minh + minv * width - 1)
            throw LIBRAW_EXCEPTION_IO_CORRUPT;
  int retrycount = 0;

  /* Set green1 and green3 to the minimum and maximum allowed values:	*/
  for (int row = 2; row < height - 2; row++)
  {
      int col;
      ushort min, max;
      for (col = 2, max = 0u, min = 0xffffu; col < int(width) - 2; col++)
      {
          if (fcol(row, col) == 1 && (min = ~(max = 0)))
              continue;
          ushort(*pix)[4];
          pix = image + row * width + col;
          short* hex = allhex[row % 3][col % 3][0];
          if (!max)
          {
              int c;
              FORC(6)
              {
                  int val = pix[hex[c]][1];
                  if (min > val)
                      min = val;
                  if (max < val)
                      max = val;
              }
          }
          pix[0][1] = min;
          pix[0][3] = max;
          switch ((row - sgrow) % 3)
          {
          case 1:
              if (row < height - 3)
              {
                  row++;
                  col--;
              }
              break;
          case 2:
              if ((min = ~(max = 0)) && (col += 2) < width - 3 && row > 2)
              {
                  row--;
                  if (retrycount++ > width * height)
                      throw LIBRAW_EXCEPTION_IO_CORRUPT;
              }
          }
      }
  }

  for (int row = 3; row < 9 && row < height - 3; row++)
	  for (int col = 3; col < 9 && col < width - 3; col++)
	  {
		  if ((fcol(row, col)) == 1)
			  continue;
          short* hex = allhex[row % 3][col % 3][0];
          int c;
		  FORC(2)
		  {
			  int idx3 = 3 * hex[4 + c] + row * width + col;
			  int idx4 = -3 * hex[4 + c] + row * width + col;
			  int maxidx = width * height;
			  if (idx3 < 0 || idx3 >= maxidx)
				  throw LIBRAW_EXCEPTION_IO_CORRUPT;
			  if (idx4 < 0 || idx4 >= maxidx)
				  throw LIBRAW_EXCEPTION_IO_CORRUPT;
		  }
	  }

  std::vector<int> tops;
  std::vector<int> lefts;
  for (int top = 3; top < height - 19; top += LIBRAW_AHD_TILE - 16)
      tops.push_back(top);
  for (int left = 3; left < width - 19; left += LIBRAW_AHD_TILE - 16)
      lefts.push_back(left);

  int buffer_count = std::max(1, xtransWorkerCount);
  size_t buffer_size = LIBRAW_AHD_TILE * LIBRAW_AHD_TILE * (ndir * 11 + 6);
  char** buffers = malloc_omp_buffers(buffer_count, buffer_size);

  // Each tile runs the stages below in this order. The serial oracle runs
  // every stage over a whole tile, tile by tile in raster order. The parallel
  // path runs one stage for every tile of a wavefront group before the next
  // stage, split into row bands unless XTransStageSplit.h finds that a row
  // reads another row's write from the same stage.
  struct XTransTile
  {
      int top;
      int left;
      char *buffer;
  };
  typedef ushort(*XTransRGB)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE][3];
  typedef short(*XTransLab)[LIBRAW_AHD_TILE][3];
  typedef float(*XTransDerivatives)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE];
  typedef char(*XTransHomogeneity)[LIBRAW_AHD_TILE][LIBRAW_AHD_TILE];
  const size_t tile_pixels = size_t(LIBRAW_AHD_TILE) * LIBRAW_AHD_TILE;
  const size_t tile_row_bytes = LIBRAW_AHD_TILE * 3 * sizeof(ushort);
  // Passes after the first work on planes 4...7, which start as copies of 0...3.
  auto tileRGB = [&](const XTransTile &tile, int pass) {
      return (XTransRGB)tile.buffer + (pass ? 4 : 0);
  };
  auto bufferLab = [&](char *buffer) {
      return (XTransLab)(buffer + tile_pixels * (ndir * 6));
  };
  auto tileDerivatives = [&](const XTransTile &tile) {
      return (XTransDerivatives)(tile.buffer + tile_pixels * (ndir * 6 + 6));
  };
  auto tileHomogeneity = [&](const XTransTile &tile) {
      return (XTransHomogeneity)(tile.buffer + tile_pixels * (ndir * 10 + 6));
  };

  // Row bounds are tile-relative and half-open: [0, LIBRAW_AHD_TILE) is the
  // whole tile.
  auto copyAndInterpolateGreen = [&](const XTransTile &tile, int first, int last) {
      const int top = tile.top, left = tile.left;
      XTransRGB rgb = tileRGB(tile, 0);
      int mrow = MIN(top + LIBRAW_AHD_TILE, height - 3);
      int mcol = MIN(left + LIBRAW_AHD_TILE, width - 3);
      const int rowEnd = MIN(mrow, top + last);
      for (int row = top + first; row < rowEnd; row++)
          for (int col = left; col < mcol; col++)
              memcpy(rgb[0][row - top][col - left], image[row * width + col], 6);
      // Copies whole rows, including those past the image, as the
      // plane-sized copy did.
      int c;
      FORC3 memcpy(rgb[c + 1][first], rgb[0][first], (last - first) * tile_row_bytes);

      /* Interpolate green horizontally, vertically, and along both diagonals:
       */
      int color[3][8];
      for (int row = top + first; row < rowEnd; row++)
          for (int col = left; col < mcol; col++)
          {
              int f;
              if ((f = fcol(row, col)) == 1)
                  continue;
              ushort (*pix)[4] = image + row * width + col;
              short* hex = allhex[row % 3][col % 3][0];
              color[1][0] = 174 * (pix[hex[1]][1] + pix[hex[0]][1]) -
                  46 * (pix[2 * hex[1]][1] + pix[2 * hex[0]][1]);
              color[1][1] = 223 * pix[hex[3]][1] + pix[hex[2]][1] * 33 +
                  92 * (pix[0][f] - pix[-hex[2]][f]);
              FORC(2)
                  color[1][2 + c] = 164 * pix[hex[4 + c]][1] +
                  92 * pix[-2 * hex[4 + c]][1] +
                  33 * (2 * pix[0][f] - pix[3 * hex[4 + c]][f] -
                      pix[-3 * hex[4 + c]][f]);
              FORC4 rgb[c ^ !((row - sgrow) % 3)][row - top][col - left][1] =
                  LIM(color[1][c] >> 8, pix[0][1], pix[0][3]);
          }
  };

  // Rows of the four pass-0 planes, as one contiguous copy did.
  auto copyPassPlanes = [&](const XTransTile &tile, int first, int last) {
      XTransRGB rgb = tileRGB(tile, 0);
      for (int plane = 0; plane < 4; plane++)
          memcpy(rgb[plane + 4][first], rgb[plane][first], (last - first) * tile_row_bytes);
  };

  /* Recalculate green from interpolated values of closer pixels:	*/
  auto recalculateGreen = [&](const XTransTile &tile, int first, int last) {
      const int top = tile.top, left = tile.left;
      XTransRGB rgb = tileRGB(tile, 1);
      int mrow = MIN(top + LIBRAW_AHD_TILE, height - 3);
      int mcol = MIN(left + LIBRAW_AHD_TILE, width - 3);
      const int rowEnd = MIN(mrow - 2, top + last);
      for (int row = MAX(top + 2, top + first); row < rowEnd; row++)
          for (int col = left + 2; col < mcol - 2; col++)
          {
              int f;
              if ((f = fcol(row, col)) == 1)
                  continue;
              ushort(*pix)[4] = image + row * width + col;
              short* hex = allhex[row % 3][col % 3][1];
              for (int d = 3; d < 6; d++)
              {
                  ushort(*rix)[3] =
                      &rgb[(d - 2) ^ !((row - sgrow) % 3)][row - top][col - left];
                  int val = rix[-2 * hex[d]][1] + 2 * rix[hex[d]][1] -
                      rix[-2 * hex[d]][f] - 2 * rix[hex[d]][f] + 3 * rix[0][f];
                  rix[0][1] = LIM(val / 3, pix[0][1], pix[0][3]);
              }
          }
  };

  /* Interpolate red and blue values for solitary green pixels:	*/
  auto interpolateSolitaryGreen = [&](const XTransTile &tile, int pass, int first, int last) {
      const int top = tile.top, left = tile.left;
      XTransRGB rgb = tileRGB(tile, pass);
      int mrow = MIN(top + LIBRAW_AHD_TILE, height - 3);
      int mcol = MIN(left + LIBRAW_AHD_TILE, width - 3);
      const int rowEnd = MIN(mrow - 2, top + last);
      int row = (top - sgrow + 4) / 3 * 3 + sgrow;
      if (row < top + first)
          row += (top + first - row + 2) / 3 * 3;
      int color[3][8];
      for (; row < rowEnd; row += 3)
          for (int col = (left - sgcol + 4) / 3 * 3 + sgcol; col < mcol - 2; col += 3)
          {
              ushort(*rix)[3] = &rgb[0][row - top][col - left];
              int h = fcol(row, col + 1);

              if (h == 1) // Incorrect pattern
                break;

              float diff[6];
              memset(diff, 0, sizeof diff);
              int c;
              for (int i = 1, d = 0; d < 6; d++, i ^= LIBRAW_AHD_TILE ^ 1, h ^= 2)
              {
                  for (c = 0; c < 2; c++, h ^= 2)
                  {
                      int g = 2 * rix[0][1] - rix[i << c][1] - rix[-i << c][1];
                      color[h][d] = g + rix[i << c][h] + rix[-i << c][h];
                      if (d > 1)
                          diff[d] += SQR((float)rix[i << c][1] - (float)rix[-i << c][1] -
                              (float)rix[i << c][h] + (float)rix[-i << c][h]) + SQR((float)g);
                  }
                  if (d > 1 && (d & 1))
                      if (diff[d - 1] < diff[d])
                          FORC(2) color[c * 2][d] = color[c * 2][d - 1];
                  if (d < 2 || (d & 1))
                  {
                      FORC(2) rix[0][c * 2] = CLIP(color[c * 2][d] / 2);
                      rix += LIBRAW_AHD_TILE * LIBRAW_AHD_TILE;
                  }
              }
          }
  };

  /* Interpolate red for blue pixels and vice versa:		*/
  auto interpolateRedBlue = [&](const XTransTile &tile, int pass, int first, int last) {
      const int top = tile.top, left = tile.left;
      XTransRGB rgb = tileRGB(tile, pass);
      int mrow = MIN(top + LIBRAW_AHD_TILE, height - 3);
      int mcol = MIN(left + LIBRAW_AHD_TILE, width - 3);
      const int rowEnd = MIN(mrow - 3, top + last);
      for (int row = MAX(top + 3, top + first); row < rowEnd; row++)
          for (int col = left + 3; col < mcol - 3; col++)
          {
              int f;
              if ((f = 2 - fcol(row, col)) == 1)
                  continue;
              ushort(*rix)[3] = &rgb[0][row - top][col - left];
              int c = (row - sgrow) % 3 ? LIBRAW_AHD_TILE : 1;
              int h = 3 * (c ^ LIBRAW_AHD_TILE ^ 1);
              for (int d = 0; d < 4; d++, rix += LIBRAW_AHD_TILE * LIBRAW_AHD_TILE)
              {
                  int i = d > 1 || ((d ^ c) & 1) ||
                      ((ABS(rix[0][1] - rix[c][1]) +
                          ABS(rix[0][1] - rix[-c][1])) <
                          2 * (ABS(rix[0][1] - rix[h][1]) +
                              ABS(rix[0][1] - rix[-h][1])))
                      ? c
                      : h;
                  rix[0][f] = CLIP((rix[i][f] + rix[-i][f] + 2 * rix[0][1] -
                      rix[i][1] - rix[-i][1]) /
                      2);
              }
          }
  };

  /* Fill in red and blue for 2x2 blocks of green:		*/
  auto fillGreenBlocks = [&](const XTransTile &tile, int pass, int first, int last) {
      const int top = tile.top, left = tile.left;
      XTransRGB rgb = tileRGB(tile, pass);
      int mrow = MIN(top + LIBRAW_AHD_TILE, height - 3);
      int mcol = MIN(left + LIBRAW_AHD_TILE, width - 3);
      const int rowEnd = MIN(mrow - 2, top + last);
      for (int row = MAX(top + 2, top + first); row < rowEnd; row++)
          if ((row - sgrow) % 3)
              for (int col = left + 2; col < mcol - 2; col++)
                  if ((col - sgcol) % 3)
                  {
                      ushort(*rix)[3] = &rgb[0][row - top][col - left];
                      short* hex = allhex[row % 3][col % 3][1];
                      int c;
                      for (int d = 0; d < 8;
                          d += 2, rix += LIBRAW_AHD_TILE * LIBRAW_AHD_TILE)
                          if (hex[d] + hex[d + 1])
                          {
                              int g = 3 * rix[0][1] - 2 * rix[hex[d]][1] - rix[hex[d + 1]][1];
                              for (c = 0; c < 4; c += 2)
                                  rix[0][c] = CLIP(
                                      (g + 2 * rix[hex[d]][c] + rix[hex[d + 1]][c]) / 3);
                          }
                          else
                          {
                              int g = 2 * rix[0][1] - rix[hex[d]][1] - rix[hex[d + 1]][1];
                              for (c = 0; c < 4; c += 2)
                                  rix[0][c] =
                                  CLIP((g + rix[hex[d]][c] + rix[hex[d + 1]][c]) / 2);
                          }
                  }
  };

  /* Convert to CIELab and differentiate in all directions:	*/
  // A direction reads only its own final RGB plane. Its Lab plane is scratch
  // that need not belong to the tile.
  auto labDerivatives = [&](const XTransTile &tile, int d, XTransLab lab) {
      XTransRGB rgb = tileRGB(tile, 0);
      XTransDerivatives drv = tileDerivatives(tile);
      const int mrow = MIN(tile.top + LIBRAW_AHD_TILE, height - 3) - tile.top;
      const int mcol = MIN(tile.left + LIBRAW_AHD_TILE, width - 3) - tile.left;
      for (int row = 2; row < mrow - 2; row++)
          for (int col = 2; col < mcol - 2; col++)
              cielab(rgb[d][row][col], lab[row][col]);
      for (int f = dir[d & 3], row = 3; row < mrow - 3; row++)
          for (int col = 3; col < mcol - 3; col++)
          {
              short(*lix)[3] = &lab[row][col];
              int g = 2 * lix[0][0] - lix[f][0] - lix[-f][0];
              drv[d][row][col] =
                  SQR(g) +
                  SQR((2 * lix[0][1] - lix[f][1] - lix[-f][1] + g * 500 / 232)) +
                  SQR((2 * lix[0][2] - lix[f][2] - lix[-f][2] - g * 500 / 580));
          }
  };

  /* Build homogeneity maps from the derivatives:			*/
  auto buildHomogeneity = [&](const XTransTile &tile) {
      XTransDerivatives drv = tileDerivatives(tile);
      XTransHomogeneity homo = tileHomogeneity(tile);
      const int mrow = MIN(tile.top + LIBRAW_AHD_TILE, height - 3) - tile.top;
      const int mcol = MIN(tile.left + LIBRAW_AHD_TILE, width - 3) - tile.left;
      memset(homo, 0, ndir * LIBRAW_AHD_TILE * LIBRAW_AHD_TILE);
      if (!rawPyCompatibility)
      {
          // The Lab plane is dead after every derivative is complete.
          // Reuse its bytes for one exact threshold map, then process
          // each direction in contiguous columns. Keep the compatibility
          // path's original loop and all final tie/averaging decisions.
          XTransLab lab = bufferLab(tile.buffer);
          if (ndir == 8)
              fsc_xtrans_homogeneity<LIBRAW_AHD_TILE, 8>(drv, lab, homo, mrow, mcol);
          else
              fsc_xtrans_homogeneity<LIBRAW_AHD_TILE, 4>(drv, lab, homo, mrow, mcol);
      }
      else
      for (int row = 4; row < mrow - 4; row++)
          for (int col = 4; col < mcol - 4; col++)
          {
              int d;
              float tr;
              for (tr = FLT_MAX, d = 0; d < ndir; d++)
                  if (tr > drv[d][row][col])
                      tr = drv[d][row][col];
              tr *= 8;
              for (int dd = 0; dd < ndir; dd++)
                  for (int v = -1; v <= 1; v++)
                      for (int h = -1; h <= 1; h++)
                          if (drv[dd][row + v][col + h] <= tr)
                              homo[dd][row][col]++;
          }
  };

  /* Average the most homogeneous pixels for the final result:	*/
  auto averageHomogeneous = [&](const XTransTile &tile, int first, int last) {
      const int top = tile.top, left = tile.left;
      XTransRGB rgb = tileRGB(tile, 0);
      XTransHomogeneity homo = tileHomogeneity(tile);
      int mrow = MIN(top + LIBRAW_AHD_TILE, height - 3) - top;
      int mcol = MIN(left + LIBRAW_AHD_TILE, width - 3) - left;
      if (height - top < LIBRAW_AHD_TILE + 4)
          mrow = height - top + 2;
      if (width - left < LIBRAW_AHD_TILE + 4)
          mcol = width - left + 2;
      const int rowEnd = MIN(mrow - 8, last);
      for (int row = MAX(MIN(top, 8), first); row < rowEnd; row++)
          for (int col = MIN(left, 8); col < mcol - 8; col++)
          {
              int v;
              int hm[8];
              for (int d = 0; d < ndir; d++)
                  for (v = -2, hm[d] = 0; v <= 2; v++)
                      for (int h = -2; h <= 2; h++)
                          hm[d] += homo[d][row + v][col + h];
              for (int d = 0; d < ndir - 4; d++)
                  if (hm[d] < hm[d + 4])
                      hm[d] = 0;
                  else if (hm[d] > hm[d + 4])
                      hm[d + 4] = 0;
              ushort max;
              int d;
              for (d = 1, max = hm[0]; d < ndir; d++)
                  if (max < hm[d])
                      max = hm[d];
              max -= max >> 3;

              int avg[4];
              memset(avg, 0, sizeof avg);
              int c;
              for (int dd = 0; dd < ndir; dd++)
                  if (hm[dd] >= max)
                  {
                      FORC3 avg[c] += rgb[dd][row][col][c];
                      avg[3]++;
                  }
              FORC3 image[(row + top) * width + col + left][c] = avg[c] / avg[3];
          }
  };

  if (xtransWorkerCount <= 1 || buffer_count <= 1)
  {
      // LibRaw's order: every stage of one tile, tile by tile in raster order.
      auto processTiles = [&]() {
          for (size_t row = 0; row < tops.size(); row++)
              for (size_t col = 0; col < lefts.size(); col++)
              {
                  if (isCancelled())
                      return;
                  const XTransTile tile = {tops[row], lefts[col], buffers[0]};
                  copyAndInterpolateGreen(tile, 0, LIBRAW_AHD_TILE);
                  for (int pass = 0; pass < passes; pass++)
                  {
                      if (pass == 1)
                          copyPassPlanes(tile, 0, LIBRAW_AHD_TILE);
                      if (pass)
                          recalculateGreen(tile, 0, LIBRAW_AHD_TILE);
                      interpolateSolitaryGreen(tile, pass, 0, LIBRAW_AHD_TILE);
                      interpolateRedBlue(tile, pass, 0, LIBRAW_AHD_TILE);
                      fillGreenBlocks(tile, pass, 0, LIBRAW_AHD_TILE);
                  }
                  for (int d = 0; d < ndir; d++)
                      labDerivatives(tile, d, bufferLab(tile.buffer));
                  buildHomogeneity(tile);
                  averageHomogeneous(tile, 0, LIBRAW_AHD_TILE);
              }
      };
      processTiles();
  }
  else
  {
      // Tiles of one wavefront group are independent. Each stage below ends
      // in a barrier, so a job reads only earlier stages' finished writes.
      const bool green_rows = fsc_xtrans_rows_independent<LIBRAW_AHD_TILE>(
          xtrans, allhex, sgrow, sgcol, FSC_XTRANS_RECALCULATED_GREEN);
      const bool red_blue_rows = fsc_xtrans_rows_independent<LIBRAW_AHD_TILE>(
          xtrans, allhex, sgrow, sgcol, FSC_XTRANS_RED_BLUE);
      const bool green_block_rows = fsc_xtrans_rows_independent<LIBRAW_AHD_TILE>(
          xtrans, allhex, sgrow, sgcol, FSC_XTRANS_GREEN_BLOCKS);
      const int band_rows = xtransBandRows;
      const int bands = LIBRAW_AHD_TILE / band_rows;
      std::vector<XTransTile> group;
      auto runGroup = [&](const std::vector<std::pair<int, int>> &positions) {
          group.clear();
          for (size_t index = 0; index < positions.size(); index++)
              group.push_back(XTransTile{tops[size_t(positions[index].first)],
                  lefts[size_t(positions[index].second)], buffers[index]});
          const int tiles = int(group.size());
          // One job per band, or per tile when a row of the stage reads
          // another row's write.
          auto inBands = [&](auto stage, bool split = true) {
              const int parts = split ? bands : 1;
              const int rows = split ? band_rows : LIBRAW_AHD_TILE;
              auto job = [&](int index, int) {
                  const int part = index % parts;
                  stage(group[size_t(index / parts)], part * rows, (part + 1) * rows);
              };
              runXTransJobs(tiles * parts, buffer_count, job);
          };
          inBands(copyAndInterpolateGreen);
          for (int pass = 0; pass < passes; pass++)
          {
              if (pass == 1)
                  inBands(copyPassPlanes);
              if (pass)
                  inBands(recalculateGreen, green_rows);
              inBands([&](const XTransTile &tile, int first, int last) {
                  interpolateSolitaryGreen(tile, pass, first, last);
              });
              inBands([&](const XTransTile &tile, int first, int last) {
                  interpolateRedBlue(tile, pass, first, last);
              }, red_blue_rows);
              inBands([&](const XTransTile &tile, int first, int last) {
                  fillGreenBlocks(tile, pass, first, last);
              }, green_block_rows);
          }
          // No Lab plane is live during this stage, so each worker uses the
          // one in its own buffer, whichever tile it differentiates.
          auto derivatives = [&](int index, int worker) {
              labDerivatives(group[size_t(index / ndir)], index % ndir,
                  bufferLab(buffers[worker]));
          };
          runXTransJobs(tiles * ndir, buffer_count, derivatives);
          auto homogeneity = [&](int index, int) { buildHomogeneity(group[size_t(index)]); };
          runXTransJobs(tiles, buffer_count, homogeneity);
          inBands(averageHomogeneous);
      };
      stagedXTransWavefront(int(tops.size()), int(lefts.size()), buffer_count, runGroup);
  }

    free_omp_buffers(buffers, buffer_count);

    border_interpolate(8);
