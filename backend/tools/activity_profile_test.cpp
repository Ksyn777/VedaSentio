#include "../src/activity/ActivityProfile.h"
#include <iostream>
#include <stdexcept>
#include <string>
using namespace activity;
void check(bool value,const char* label) {
    if (!value) throw std::runtime_error(label);
}
int main() {
    try {
        auto f=features({1800,600,1200,2400,3000});
        check(f.count==5 && f.longest_gap_seconds==600,"feature extraction");
        std::vector<Features> day(7,f);
        check(std::string(assess(false,f,day).status)=="unknown","no coverage");
        check(std::string(assess(true,f,{}).status)=="learning","cold start");
        check(std::string(assess(true,f,day).status)=="normal","normal");
        check(std::string(assess(true,{1,3500},day).reason)=="low_activity","low");
        check(std::string(assess(true,{12,300},day).reason)=="high_activity","high");
        check(std::string(assess(true,{5,2500},day).reason)=="long_gap","gap");
        check(std::string(assess(true,features({}),std::vector<Features>(7,{0,3600})).status)=="normal","quiet night");
        check(std::string(assess(true,f,std::vector<Features>(7,{12,300})).reason)=="low_activity","different household");
        auto updated=std::vector<Features>(7,{7,500});
        check(assess(true,{7,500},updated).count_low==6,"updated profile");
        check(assess(true,f,day).count_low==4 && assess(true,f,day).count_high==6,"learned bounds");
        std::cout<<"[ACTIVITY] 11 profile checks PASS\n";
        return 0;
    } catch (const std::exception& e) {std::cerr<<e.what()<<'\n';return 1;}
}
