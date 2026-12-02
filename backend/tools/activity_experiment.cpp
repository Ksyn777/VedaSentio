// Offline adapter to the exact production model #92.
#include "../src/activity/ActivityProfile.h"
#include <chrono>
#include <iostream>
#include <string>
#include <vector>

int main(int argc, char** argv) {
    if (argc != 2) return 2;
    const std::string mode = argv[1];
    int n;
    if (mode == "features") {
        while (std::cin >> n) {
            if (n < 0 || n > 10000) return 2;
            std::vector<int> offsets(n);
            for (auto& x : offsets)
                if (!(std::cin >> x) || x < 0 || x >= 3600) return 2;
            auto f = activity::features(offsets);
            std::cout << f.count << ' ' << f.longest_gap_seconds << '\n';
        }
    } else if (mode == "assess") {
        int complete;
        activity::Features f;
        while (std::cin >> complete >> f.count >> f.longest_gap_seconds >> n) {
            if ((complete != 0 && complete != 1) || n < 0 || n > 28) return 2;
            std::vector<activity::Features> earlier(n);
            for (auto& x : earlier)
                if (!(std::cin >> x.count >> x.longest_gap_seconds)) return 2;
            const auto t = std::chrono::steady_clock::now();
            const auto a = activity::assess(complete != 0, f, earlier);
            const auto ns = std::chrono::duration_cast<std::chrono::nanoseconds>(
                std::chrono::steady_clock::now() - t).count();
            std::cout << a.status << ' ' << a.reason << ' ' << a.count_low << ' '
                      << a.count_high << ' ' << a.gap_high_seconds << ' ' << ns << '\n';
        }
    } else return 2;
    return std::cin.eof() ? 0 : 2;
}
