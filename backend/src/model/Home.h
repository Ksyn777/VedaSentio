#pragma once
#include <string>
struct Home {
    std::string id;
    std::string name;
    std::string created_at;
    long long revision = 1;
};
