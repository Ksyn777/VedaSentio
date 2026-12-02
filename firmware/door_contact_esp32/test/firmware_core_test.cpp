#include "../include/FirmwareCore.h"
#include <iostream>
#include <stdexcept>
#include <string>

using namespace firmware;
unsigned checks = 0;
void check(bool value, const char* message) {
    if (!value) throw std::runtime_error(message);
    ++checks;
}

int main() {
    try {
        Config config{"qa-wifi","qa-password","broker.test",8883,
            "-----BEGIN CERTIFICATE-----\nfixture\n-----END CERTIFICATE-----",
            "home_qa","door_qa","device_qa","qa-secret",19,Profile::door,true};
        check(valid_config(config),"configuration shape");
        Config bad = config;
        bad.wifi_ssid = "CHANGE_ME";
        check(!valid_config(bad),"placeholder blocked");
        bad = config; bad.ca_pem = "";
        check(!valid_config(bad),"missing CA blocked");
        bad = config; bad.home_id = "home/+";
        check(!valid_config(bad),"topic wildcard blocked");
        bad = config; bad.mqtt_password = nullptr;
        check(!valid_config(bad),"missing credential blocked");
        bad = config; bad.broker_port = 0;
        check(!valid_config(bad),"port zero blocked");
        char topic[160];
        check(event_topic(config,topic,sizeof(topic)) &&
            std::string(topic)=="vedasentio/home_qa/door_qa/event","topic scope");
        const std::string max_id(64,'x');
        config.home_id = max_id.c_str(); config.device_id = max_id.c_str();
        check(event_topic(config,topic,sizeof(topic)) &&
            std::string(topic).size()==146,"max IDs");
        char tiny[12];
        check(!event_topic(config,tiny,sizeof(tiny)),"truncation blocked");
        check(!valid_id(std::string(65,'x').c_str()),"oversize ID");

        DebouncedInput input(200);
        check(!input.sample(false,0).valid,"initial unstable");
        check(!input.sample(true,20).valid,"bounce");
        check(!input.sample(false,30).valid,"bounce reset");
        auto closed = input.sample(false,230);
        check(closed.valid && !closed.value && closed.version==1,"stable initial");
        check(input.sample(true,250).version==1,"edge debounce");
        auto opened = input.sample(true,450);
        check(opened.valid && opened.value && opened.version==2,"stable change");
        check(input.sample(true,600).version==2,"no duplicate");
        Delivery d;
        check(d.heartbeat_due(0) && !d.state_due(opened),"heartbeat first");
        d.heartbeat_published(0);
        check(!d.heartbeat_due(29999) && d.heartbeat_due(30000),"heartbeat period");
        check(d.state_due(opened),"initial snapshot");
        // GPIO keeps sampling while transport is disconnected or blocked.
        check(input.sample(false,700).version==2,"sample independently");
        auto latest = input.sample(false,900);
        d.state_published(opened);
        check(d.state_due(latest),"old completion cannot hide new state");
        d.state_published(latest);
        check(!d.state_due(latest),"unchanged state suppressed");
        d.disconnected();
        check(d.heartbeat_due(901) && !d.state_due(latest),"reconnect heartbeat first");
        d.heartbeat_published(901);
        check(d.state_due(latest),"reconnect resynchronizes state");
        check(!d.state_due(Snapshot{}),"no unstable state");

        check(std::string(event_type(Profile::door,true))=="door_opened","door profile");
        check(std::string(event_type(Profile::sos,false))=="sos_resolved","SOS clear profile");
        check(std::string(event_type(Profile::flood,true))=="flood_detected" &&
              std::string(event_type(Profile::flood,false))=="flood_cleared","flood profile");
        check(std::string(event_type(Profile::pir,true))=="motion_detected" &&
              std::string(event_type(Profile::pir,false))=="motion_cleared","PIR profile");
        Snapshot pressed, released, reset_pressed;
        pressed.valid = released.valid = reset_pressed.valid = true;
        pressed.value = reset_pressed.value = true;
        SosLatch sos;
        check(!sos.update(released,released).valid,"SOS reboot without clear");
        auto alert = sos.update(pressed,released);
        check(alert.valid && alert.value,"SOS press latched");
        check(sos.update(released,released).value,"SOS release does not clear");
        check(sos.update(released,released).version==alert.version,"SOS repeat suppressed");
        auto cleared = sos.update(released,reset_pressed);
        check(cleared.valid && !cleared.value && cleared.version==alert.version+1,"explicit reset");
        check(sos.update(pressed,reset_pressed).value,"new press with reset held");
        check(sos.update(released,reset_pressed).value,"held reset cannot clear next SOS");
        SosLatch boot_reset;
        check(!boot_reset.update(released,reset_pressed).valid,"held reset at boot ignored");
        SosLatch simultaneous;
        simultaneous.update(released,released);
        check(simultaneous.update(pressed,reset_pressed).value,"simultaneous press wins");
        check(simultaneous.update(released,reset_pressed).value,"release with held reset cannot clear");

        Retry retry;
        check(retry.ready(0),"first attempt immediate");
        retry.failed(0,100);
        check(retry.delay()==1100 && !retry.ready(1099) && retry.ready(1100),"retry+jitter");
        retry.failed(1100);
        check(retry.delay()==2000,"exponential retry");
        for (int i=0;i<10;++i) retry.failed(0,500);
        check(retry.delay()==30000,"retry cap");
        retry.reset();
        check(retry.ready(0),"success reset");
        retry.failed(UINT32_MAX-499);
        check(!retry.ready(499) && retry.ready(500),"millis wrap retry");
        DebouncedInput rollover(200);
        rollover.sample(true,UINT32_MAX-99);
        check(rollover.sample(true,100).valid,"millis wrap debounce");
        std::cout << "[FIRMWARE] " << checks << " host-native checks PASS\n";
        return 0;
    } catch (const std::exception& e) {
        std::cerr << "[FIRMWARE] FAIL: " << e.what() << '\n';
        return 1;
    }
}
