// Stress test for the virtual clock in SKILL.md (section 5).
//
// Each round parks a worker in sys::condition_variable::wait_for (via
// RequestTracker::awaitResponse) and another in sys::this_thread::sleep_for,
// waits for wait_for_waiters(1), advances the clock and joins. A lost wakeup
// shows up as a hang (caught by the script's timeout) or as
// wait_for_waiters() timing out. Run under SANITIZE=thread to check for races.
//
// STRESS_ITERATIONS overrides the round count (default 5000).
#include "example.hpp"

#include <cstdio>
#include <cstdlib>
#include <thread>

namespace {
struct CountingSubscriber {
    int timeouts = 0;
    void onMessage(std::span<const uint8_t>) {}
    void onTimeout() { ++timeouts; }
};
struct NullTransport {
    bool send(std::span<const uint8_t>) { return true; }
    std::optional<std::vector<uint8_t>> pollReceive() { return std::nullopt; }
};
} // namespace

int main() {
    using namespace std::chrono_literals;
    const char* env = std::getenv("STRESS_ITERATIONS");
    const int rounds = env ? std::atoi(env) : 5000;
    int wrong_timeouts = 0, not_parked = 0;

    for (int i = 0; i < rounds; ++i) {
        sys::steady_clock::reset();

        NullTransport transport;
        CountingSubscriber subscriber;
        RequestTracker sut{transport, subscriber, std::chrono::duration_cast<sys::steady_clock::duration>(30s)};
        const uint8_t request[1]{0x01};
        sut.sendRequest(request);

        std::thread worker([&] { sut.awaitResponse(); });
        if (!sys::steady_clock::wait_for_waiters(1)) ++not_parked;
        sys::steady_clock::advance_by(30s);
        worker.join();
        if (subscriber.timeouts != 1) ++wrong_timeouts;

        std::thread sleeper([] { sys::this_thread::sleep_for(5s); });
        if (!sys::steady_clock::wait_for_waiters(1)) ++not_parked;
        sys::steady_clock::advance_by(5s);
        sleeper.join();
    }

    std::printf("virtual_clock_stress: rounds=%d wrong_timeouts=%d wait_for_waiters_timeouts=%d\n",
                rounds, wrong_timeouts, not_parked);
    return (wrong_timeouts || not_parked) ? 1 : 0;
}
