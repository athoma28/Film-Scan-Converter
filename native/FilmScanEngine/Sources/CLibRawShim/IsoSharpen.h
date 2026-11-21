#ifndef FSC_ISO_SHARPEN_H
#define FSC_ISO_SHARPEN_H

#include <dispatch/dispatch.h>
#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

// Small previews avoid dispatch overhead. The caller supplies its current
// decode worker budget; this stage never creates more than eight workers.
inline int fsc_iso_sharpen_worker_count(int width, int height, int requestedWorkers) {
    if (width < 3 || height < 3
        || static_cast<std::size_t>(width) * static_cast<std::size_t>(height) < 1024 * 1024) {
        return 1;
    }
    return std::max(1, std::min({requestedWorkers, 8, height - 2}));
}

namespace fsc_iso_sharpen_detail {

struct RowBand {
    int firstRow;
    int endRow;
    std::vector<uint16_t> previous;
    std::vector<uint16_t> current;
    std::vector<uint16_t> next;
    std::vector<uint16_t> trailingHalo;

    RowBand(uint16_t *pixels, int width, int first, int end, bool needsTrailingHalo)
        : firstRow(first), endRow(end), previous(static_cast<std::size_t>(width) * 3),
          current(previous.size()), next(previous.size()),
          trailingHalo(needsTrailingHalo ? previous.size() : 0) {
        const auto rowBytes = previous.size() * sizeof(uint16_t);
        std::memcpy(previous.data(), pixels + static_cast<std::size_t>(first - 1) * previous.size(),
            rowBytes);
        std::memcpy(current.data(), pixels + static_cast<std::size_t>(first) * previous.size(),
            rowBytes);
        if (needsTrailingHalo) {
            std::memcpy(trailingHalo.data(), pixels + static_cast<std::size_t>(end) * previous.size(),
                rowBytes);
        }
    }

    void apply(uint16_t *pixels, int width) {
        const auto rowComponents = previous.size();
        const auto rowBytes = rowComponents * sizeof(uint16_t);
        for (int row = firstRow; row < endRow; ++row) {
            // Interior future rows belong exclusively to this worker. The
            // neighboring band's first row must instead come from its frozen
            // original halo, captured before any in-place writes begin.
            const uint16_t *source = row == endRow - 1 && !trailingHalo.empty()
                ? trailingHalo.data()
                : pixels + static_cast<std::size_t>(row + 1) * rowComponents;
            std::memcpy(next.data(), source, rowBytes);
            auto *output = pixels + static_cast<std::size_t>(row) * rowComponents;
            for (int col = 1; col < width - 1; ++col) {
                for (int c = 0; c < 3; ++c) {
                    const int i = col * 3 + c;
                    // Preserve the original double arithmetic, clamp, and
                    // truncating conversion, including its evaluation order.
                    const double blur = (previous[i] + current[i - 3] + 4.0 * current[i]
                        + current[i + 3] + next[i]) / 8.0;
                    output[i] = static_cast<uint16_t>(std::max(0.0, std::min(
                        current[i] + 0.18 * (current[i] - blur), 65535.0)));
                }
            }
            previous.swap(current);
            current.swap(next);
        }
    }
};

} // namespace fsc_iso_sharpen_detail

// Only the low-ISO RGB16 sharpening stage uses this helper. It writes disjoint
// interior rows; image borders and all sample arithmetic remain unchanged.
// Allocation and original halo capture complete before dispatch, and dispatch
// drains synchronously before the caller may release the image or scratch.
inline void fsc_iso_sharpen_rgb16(uint16_t *pixels, int width, int height, int requestedWorkers) {
    if (!pixels || width < 3 || height < 3) { return; }
    const int workerCount = std::max(1, std::min({requestedWorkers, 8, height - 2}));
    if (workerCount == 1) {
        // Retain the original direct loop for small previews and a requested
        // serial decode; it needs neither halo storage nor band dispatch.
        std::vector<uint16_t> previous(width * 3), current(width * 3), next(width * 3);
        std::memcpy(previous.data(), pixels, previous.size() * sizeof(uint16_t));
        std::memcpy(current.data(), pixels + width * 3, current.size() * sizeof(uint16_t));
        for (int row = 1; row < height - 1; ++row) {
            std::memcpy(next.data(), pixels + (row + 1) * width * 3, next.size() * sizeof(uint16_t));
            for (int col = 1; col < width - 1; ++col) {
                for (int c = 0; c < 3; ++c) {
                    const int i = col * 3 + c;
                    const double blur = (previous[i] + current[i - 3] + 4.0 * current[i]
                        + current[i + 3] + next[i]) / 8.0;
                    pixels[row * width * 3 + i] = static_cast<uint16_t>(std::max(0.0, std::min(
                        current[i] + 0.18 * (current[i] - blur), 65535.0)));
                }
            }
            previous.swap(current);
            current.swap(next);
        }
        return;
    }

    std::vector<fsc_iso_sharpen_detail::RowBand> bands;
    bands.reserve(static_cast<std::size_t>(workerCount));
    const int interiorRows = height - 2;
    for (int worker = 0; worker < workerCount; ++worker) {
        const int first = 1 + interiorRows * worker / workerCount;
        const int end = 1 + interiorRows * (worker + 1) / workerCount;
        bands.emplace_back(pixels, width, first, end, true);
    }
    struct Context {
        uint16_t *pixels;
        int width;
        std::vector<fsc_iso_sharpen_detail::RowBand> *bands;
    } context = {pixels, width, &bands};
    dispatch_apply_f(static_cast<std::size_t>(workerCount),
        dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &context,
        [](void *rawContext, std::size_t worker) {
            auto *context = static_cast<Context *>(rawContext);
            (*context->bands)[worker].apply(context->pixels, context->width);
        });
}

#endif
