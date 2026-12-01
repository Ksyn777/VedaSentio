#pragma once
#include <algorithm>
#include <cstddef>
#include <vector>

namespace activity {
constexpr int window_seconds = 3600;
constexpr std::size_t minimum_samples = 7;

struct Features {
    int count = 0;
    int longest_gap_seconds = window_seconds;
};

// Input consists of offsets of actual opening transitions in [0,3600).
inline Features features(std::vector<int> offsets) {
    std::sort(offsets.begin(), offsets.end());
    Features result{static_cast<int>(offsets.size()), 0};
    int previous = 0;
    for (int offset : offsets) {
        result.longest_gap_seconds = std::max(result.longest_gap_seconds, offset - previous);
        previous = offset;
    }
    result.longest_gap_seconds = std::max(result.longest_gap_seconds, window_seconds - previous);
    return result;
}

struct Assessment {
    const char* status = "unknown";
    const char* reason = "incomplete_observation";
    std::size_t samples = 0;
    int count_low = 0;
    int count_high = 0;
    int gap_high_seconds = window_seconds;
};

// Empirical order-statistic quantiles, no fitted constants derived from test labels.
inline int quantile(std::vector<int> values, std::size_t numerator) {
    std::sort(values.begin(), values.end());
    return values[(values.size() - 1) * numerator / 10];
}

inline Assessment assess(bool complete, const Features& observed,
                         const std::vector<Features>& earlier) {
    Assessment a;
    a.samples = earlier.size();
    if (!complete) return a;
    a.status = "learning";
    a.reason = "insufficient_history";
    if (earlier.size() < minimum_samples) return a;
    std::vector<int> counts, gaps;
    for (const auto& row : earlier) {
        counts.push_back(row.count);
        gaps.push_back(row.longest_gap_seconds);
    }
    a.count_low = std::max(0, quantile(counts, 1) - 1);
    a.count_high = quantile(counts, 9) + 1;
    a.gap_high_seconds = std::min(window_seconds, quantile(gaps, 9) + 300);
    a.status = "normal";
    a.reason = "within_profile";
    if (observed.count < a.count_low) {
        a.status = "anomaly"; a.reason = "low_activity";
    } else if (observed.count > a.count_high) {
        a.status = "anomaly"; a.reason = "high_activity";
    } else if (a.count_low > 0 && observed.longest_gap_seconds > a.gap_high_seconds) {
        a.status = "anomaly"; a.reason = "long_gap";
    }
    return a;
}
}
