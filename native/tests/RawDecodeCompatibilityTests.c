#include "../FilmScanEngine/Sources/CLibRawShim/RawDecodeCompatibility.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

static void make_x_t5(libraw_data_t *raw) {
    memset(raw, 0, sizeof(*raw));
    raw->idata.maker_index = LIBRAW_CAMERAMAKER_Fujifilm;
    strcpy(raw->idata.model, "X-T5");
    raw->idata.filters = 9;
    raw->makernotes.fuji.RAFDataGeneration = 4;
    raw->makernotes.fuji.RAFData_ImageSizeTable[0] = 7752;
    raw->makernotes.fuji.RAFData_ImageSizeTable[1] = 5184;
    raw->sizes.raw_width = 7872;
    raw->sizes.raw_height = 5196;
    raw->sizes.width = raw->sizes.iwidth = 7752;
    raw->sizes.height = raw->sizes.iheight = 5178;
    raw->sizes.top_margin = 6;
    // Sentinels for fields that must survive compatibility handling.
    raw->sizes.flip = 6;
    raw->sizes.raw_pitch = 15744;
    raw->color.black = 1024;
    raw->idata.xtrans[0][0] = 1;
    raw->sizes.raw_inset_crops[0].cwidth = 7728;
    raw->rawdata.sizes = raw->sizes;
}

static void expect_unchanged(libraw_data_t *raw, libraw_data_t *expected) {
    memcpy(expected, raw, sizeof(*raw));
    fsc_restore_legacy_raw_geometry(raw);
    fsc_restore_legacy_raw_color(raw);
    assert(memcmp(raw, expected, sizeof(*raw)) == 0);
}

static void make_x_t5_color(libraw_data_t *raw) {
    const float xyz[4][3] = {
        {1.1809f, -0.5358f, -0.1141f},
        {-0.4248f, 1.2164f, 0.2343f},
        {-0.0514f, 0.1097f, 0.5848f},
        {0.f, 0.f, 0.f}
    };
    make_x_t5(raw);
    fsc_restore_legacy_raw_geometry(raw);
    memcpy(raw->color.cam_xyz, xyz, sizeof(xyz));
    raw->color.pre_mul[0] = 2.162749f;
    raw->color.rgb_cam[0][0] = 1.256047487f;
    raw->color.cam_mul[0] = 631.f;
    raw->color.cam_mul[1] = 302.f;
    raw->color.cam_mul[2] = 567.f;
    raw->rawdata.color = raw->color;
}

static void check_half_size_phase(libraw_data_t *raw) {
    make_x_t5(raw);
    fsc_restore_legacy_raw_geometry(raw);
    raw->sizes.iwidth = raw->sizes.width / 2;
    raw->sizes.iheight = raw->sizes.height / 2;
    const int width = raw->sizes.iwidth;
    const int height = raw->sizes.iheight;
    raw->params.half_size = 1;
    const char *cfa[] = {"110112", "112110", "201021", "112110", "110112", "021201"};
    for (int row = 0; row < 6; ++row) {
        for (int col = 0; col < 6; ++col) raw->idata.xtrans[row][col] = cfa[row][col] - '0';
    }
    raw->image = (unsigned short (*)[4])calloc((size_t)width * height, sizeof(*raw->image));
    assert(raw->image);
    raw->image[0][0] = 7;
    raw->image[1][1] = 19;
    raw->image[2][0] = 10;
    raw->image[width][0] = 17;
    const int last = (height - 3) * width + width - 2;
    raw->image[last - 1][2] = 65535;
    raw->image[last + 1][2] = 65535;

    // Other profiles never install the callback. Full-size, cropped, and
    // unknown CFA layouts must still decline the correction inside it.
    fsc_restore_legacy_half_size_phase(raw, 0);
    raw->params.half_size = 0;
    fsc_restore_legacy_half_size_phase(raw, 1);
    raw->params.half_size = 1;
    raw->makernotes.fuji.CropMode = 1;
    fsc_restore_legacy_half_size_phase(raw, 1);
    raw->makernotes.fuji.CropMode = 0;
    raw->idata.xtrans[0][0] = 0;
    fsc_restore_legacy_half_size_phase(raw, 1);
    raw->idata.xtrans[0][0] = 1;
    raw->sizes.iwidth--;
    fsc_restore_legacy_half_size_phase(raw, 1);
    raw->sizes.iwidth++;
    raw->image[3][0] = 1;
    fsc_restore_legacy_half_size_phase(raw, 1);
    raw->image[3][0] = 0;
    assert(raw->idata.filters == 9 && raw->image[1][0] == 0);

    // Both earlier candidates have color, so LibRaw owns the normal CFA fill.
    raw->image[1][2] = 31;
    fsc_restore_legacy_half_size_phase(raw, 1);
    assert(raw->idata.filters == 9 && raw->image[1][0] == 0);

    // Column two has no red/blue. Test the older selector's second candidate.
    raw->image[2][0] = 0;
    fsc_restore_legacy_half_size_phase(raw, 1);
    assert(raw->idata.filters == 0 && raw->image[2][2] == 15);

    // Darken column one to reproduce the two historical RAFs. Verify the
    // horizontal average, untouched green, row stride, and right-hand neighbor.
    raw->idata.filters = 9;
    raw->image[1][2] = 0;
    raw->image[2][0] = 10;
    fsc_restore_legacy_half_size_phase(raw, 1);
    assert(raw->idata.filters == 0 && raw->image[1][0] == 8);
    assert(raw->image[1][1] == 19 && raw->image[width + 1][0] == 0);
    assert(raw->image[last][2] == 65535);
    free(raw->image);
    raw->image = NULL;
}

int main(void) {
    libraw_data_t *raw = (libraw_data_t *)calloc(1, sizeof(*raw));
    libraw_data_t *expected = (libraw_data_t *)calloc(1, sizeof(*expected));
    assert(raw && expected);

    make_x_t5(raw);
    memcpy(expected, raw, sizeof(*raw));
    expected->sizes.left_margin = 60;
    expected->sizes.height = expected->sizes.iheight = 5184;
    expected->rawdata.sizes = expected->sizes;
    fsc_restore_legacy_raw_geometry(raw);
    assert(memcmp(raw, expected, sizeof(*raw)) == 0);
    // Already restored / LibRaw 0.21.4 geometry stays unchanged.
    expect_unchanged(raw, expected);

    // Camera crop modes and converted DNGs must retain their own coordinates.
    const unsigned short crop_modes[] = {1, 2, 4};
    for (unsigned i = 0; i < sizeof(crop_modes) / sizeof(crop_modes[0]); ++i) {
        make_x_t5(raw);
        raw->makernotes.fuji.CropMode = crop_modes[i];
        expect_unchanged(raw, expected);
    }
    make_x_t5(raw);
    raw->idata.dng_version = 0x01040000;
    expect_unchanged(raw, expected);

    // An adjacent camera model is not evidence of the same source contract.
    make_x_t5(raw);
    strcpy(raw->idata.model, "X-H2");
    expect_unchanged(raw, expected);
    make_x_t5(raw);
    raw->idata.maker_index = LIBRAW_CAMERAMAKER_Sony;
    expect_unchanged(raw, expected);
    make_x_t5(raw);
    raw->idata.filters = 0x94949494;
    expect_unchanged(raw, expected);

    // Incomplete metadata and future sensor/layout changes are not repaired
    // by guessing dimensions or expanding beyond the recorded active area.
    make_x_t5(raw);
    raw->makernotes.fuji.RAFDataGeneration = 0;
    expect_unchanged(raw, expected);
    make_x_t5(raw);
    raw->makernotes.fuji.RAFData_ImageSizeTable[1] = 0;
    expect_unchanged(raw, expected);
    make_x_t5(raw);
    raw->sizes.raw_height = 5178;
    expect_unchanged(raw, expected);
    make_x_t5(raw);
    raw->sizes.width = 7728;
    expect_unchanged(raw, expected);
    make_x_t5(raw);
    raw->sizes.top_margin = 12;
    expect_unchanged(raw, expected);

    make_x_t5_color(raw);
    memcpy(expected, raw, sizeof(*raw));
    memset(expected->color.cam_xyz, 0, sizeof(expected->color.cam_xyz));
    memset(expected->color.rgb_cam, 0, sizeof(expected->color.rgb_cam));
    for (int channel = 0; channel < 3; ++channel) {
        expected->color.pre_mul[channel] = 1.f;
        expected->color.rgb_cam[channel][channel] = 1.f;
    }
    expected->rawdata.color = expected->color;
    expected->rawdata.ioparams.raw_color = 1;
    fsc_restore_legacy_raw_color(raw);
    // In particular, camera WB, black level, and geometry must be retained.
    assert(memcmp(raw, expected, sizeof(*raw)) == 0);
    expect_unchanged(raw, expected);

    make_x_t5_color(raw);
    raw->color.cam_xyz[0][0] = 1.2f;
    expect_unchanged(raw, expected);
    make_x_t5_color(raw);
    raw->makernotes.fuji.CropMode = 2;
    expect_unchanged(raw, expected);
    make_x_t5_color(raw);
    raw->idata.dng_version = 0x01040000;
    expect_unchanged(raw, expected);

    check_half_size_phase(raw);
    free(expected);
    free(raw);
    puts("RAW decode compatibility checks passed.");
    return 0;
}
