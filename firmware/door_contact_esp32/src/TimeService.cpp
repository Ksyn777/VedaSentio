#include "TimeService.h"
#include <time.h>
#include "NetworkManager.h"

namespace {
bool requested = false;
uint32_t last_request = 0;
}

bool isTimeSynchronized() {
    // Sanity check, not proof of trusted NTP. TLS still checks cert validity.
    return time(nullptr) >= 1704067200;
}

void updateTimeSynchronization() {
    if (!isWifiConnected() || isTimeSynchronized()) return;
    const uint32_t now = millis();
    if (!requested || now - last_request >= 15000U) {
        requested = true;
        last_request = now;
        configTime(0, 0, "pl.pool.ntp.org", "pool.ntp.org");
    }
}

bool getUtcTimestamp(char* buffer, size_t bufferSize) {
    const time_t now = time(nullptr);
    if (now < 1704067200) return false;
    struct tm utc;
    if (!gmtime_r(&now, &utc)) return false;
    return strftime(buffer, bufferSize, "%Y-%m-%dT%H:%M:%SZ", &utc) != 0;
}
