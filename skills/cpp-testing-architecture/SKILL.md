---
name: cpp-testing-architecture
description: Architectural guidelines and C++20/23 patterns for structuring Unit, Component (Sociable), and Integration tests with GoogleTest and GoogleMock, balancing stateful Fakes against StrictMock without virtual dispatch, and controlling time and concurrency deterministically.
---

# C++ Testing Architecture & GTest/GMock Guidelines

Use this skill when designing test suites, test harnesses, or testable interfaces for modern C++ (C++20/23) systems (e.g., message brokers, protocol stacks, state machines, embedded/low-latency services), complementing `cpp-zero-cost-composition`.

---

## 1. The C++ Testing Trophy (Granularity Rules)

Avoid the anti-pattern of mocking every neighboring class. In C++, most critical defects (use-after-free, lifetime mismatches, deadlocks, protocol state desynchronization) occur at the **boundaries between collaborating classes**, not inside isolated functions.

| Test Level | What Runs Real | What Is Replaced | Primary Goal | Target Speed |
| :--- | :--- | :--- | :--- | :--- |
| **Unit Test** | Single class or pure function (parsers, codecs, ring buffers, math) | All external collaborators (Mocks/Stubs) | Branch coverage, edge cases, algorithmic invariants | `< 0.1 ms` |
| **Component Test** *(Sociable)* | Core subsystem assembled with real internal classes (`Broker` + `Router` + `Session` + `TimerWheel`) | Only system boundaries: Network/Hardware I/O, OS Pollers, 3rd-party clients (`Fakes` / `Mocks`) | Ownership, lifetimes, concurrency, timeout recovery, internal protocols | `0.1 – 5 ms` |
| **Integration / E2E Test** | Full application + DI/Factory wiring + OS sockets/IPC/3rd-party libs | Only external remote services (or nothing) | Wiring, configuration variants, throughput, OS resource limits | `10 ms – 1 s` |

---

## 2. Stateful Fakes vs. GMock Decision Matrix

Choose the test double based on whether the boundary has **internal state** or is a **pure interaction/observer**:

| Boundary Scenario | Preferred Double | Rationale |
| :--- | :--- | :--- |
| **Transport / Socket / Queue / Storage** | **Manual Stateful Fake** (`FakeTransport`) | Maintains message queues, connection state, and framing. Avoids brittle chains of `WillOnce`/`Invoke` and survives internal refactoring. |
| **Observers / Callbacks / Alerts** (`ISubscriber`, `MetricsSink`) | **GMock** (`StrictMock` / `InSequence`) | No state to query afterward; you want proof that a specific notification fired in the right order. |
| **Single-shot Error Injection** (e.g., `send()` fails once with `EAGAIN`) | **GMock** or **Fake error toggle** | `EXPECT_CALL(...).WillOnce(Return(Err))` is concise for transient faults without writing a new subclass. |

**Rule of Thumb:** Never assert both internal state on a Fake *and* `EXPECT_CALL` sequences on the same boundary object in a single test.

---

## 3. Zero-Cost Test Injection (Harmonized with `cpp-zero-cost-composition`)

Production types must **never** add `virtual` destructors/methods or heap allocations (`std::unique_ptr`) solely to support testing.

### A. Concept Constraints & Reference Stripping
* Define behavioral concepts (`TransportLike`, `PollerLike`, `SubscriberLike`) for boundaries.
* Always apply `std::remove_reference_t<T>` inside orchestrator constraints so both **value types** (production) and **lvalue references** (Fakes/GMocks) satisfy the concept.

### B. Binding Non-Movable Mocks & Stateful Fakes via CTAD
* Because `testing::StrictMock<T>` has deleted copy/move constructors, and stateful Fakes (`FakeTransport`) must be inspected by the test after execution, orchestrators store dependencies via template parameters (`Transport m_transport;`) with a forwarding constructor and CTAD guide:
  * **Production:** `Broker{RealTransport{cfg}}` $\rightarrow$ deduces value types, stored contiguously on the stack.
  * **Test Harness:** `Broker{fake_transport, strict_subscriber}` $\rightarrow$ deduces lvalue references (`FakeTransport&`, `StrictMock<MockSubscriber>&`), zero heap allocation, full access to inspect `fake_transport` in assertions.

---

## 4. Deterministic Time & Concurrency Architecture

### Rule 1: Ban Raw Sleeps & Wall-Clock Calls in Tests and Domain Code
* **In test code (`*_test.cpp`):** Strictly **ban** `std::this_thread::sleep_for`, `std::this_thread::sleep_until`, and `std::chrono::steady_clock::now()`. Tests must never wait on wall-clock time.
* **In production domain code:** Never call `std::chrono::steady_clock`, `std::condition_variable::wait_for`, or `std::this_thread::sleep_for` directly. Route all time and timed-wait primitives through a thin `sys::` namespace alias:

```cpp
namespace sys {
#ifdef UNIT_TEST_BUILD
using steady_clock = testing_std_extension::chrono::steady_clock;
using condition_variable = testing_std_extension::condition_variable;
using condition_variable_any = testing_std_extension::condition_variable_any;
namespace this_thread = testing_std_extension::this_thread;
#else
using steady_clock = std::chrono::steady_clock;
using condition_variable = std::condition_variable;
using condition_variable_any = std::condition_variable_any;
namespace this_thread = std::this_thread;
#endif
} // namespace sys
```

* **How it works:**
  * In production builds, `sys::` compiles away to standard `std::` types with **zero runtime overhead**.
  * In test builds, `testing_std_extension::chrono::steady_clock` is backed by an atomic nanosecond counter (`now()`, `advance_by(delta)`, `advance_to(tp)`) coupled to a shared condition variable. Calling `advance_by(30s)` atomically advances virtual time **and** wakes all threads parked inside `sys::condition_variable::wait_for`/`wait_until` or `sys::this_thread::sleep_for` instantaneously.
  * When testing asynchronous background workers, synchronize entry into the wait state via `wait_for_waiters(N)` (with a bounded safety timeout) before calling `advance_by()` so the worker never misses the time jump. `wait_for_waiters(N)` returning `true` guarantees N threads are already blocked: the waiter count and the deadline check happen under the same clock mutex that `advance_by()` takes.
  * The virtual clock is **process-global**. Call `sys::steady_clock::reset()` in every fixture's `SetUp()` so each test starts at time zero.
  * Only the **predicate** overloads of `wait`/`wait_for`/`wait_until` exist in test builds. Domain code using the `std::cv_status` overloads fails to compile there instead of silently using the real clock; switch it to the predicate form.
  * Every translation unit that uses `sys::` and ends up in the test binary must be compiled with `UNIT_TEST_BUILD`. Linking a library built for production into a test binary that also uses `sys::` gives two different `sys::steady_clock` types under one name (an ODR violation). Compile domain sources into a separate test-variant library.

### Rule 2: Hard Virtual-Clock Boundaries (Mandatory LLM Audit Rule)
Virtual time (`sys::steady_clock::advance_by()`) **only** controls code compiled against `sys::`. When reviewing or generating tests, **always flag and isolate** primitives that bypass `sys::` and bind directly to the OS kernel or precompiled binaries:

| Primitive / Dependency | Why `advance_by()` Cannot Control It | Required Testing Strategy |
| :--- | :--- | :--- |
| **OS Pollers & Timers** (`epoll_wait`, `select`, `poll`, `timerfd`, `nanosleep`) | Enters the kernel directly and measures time against `CLOCK_MONOTONIC` / `CLOCK_REALTIME`. | Abstract behind `PollerLike` / `TransportLike` and inject a `FakePoller` / `FakeTransport` in Component Tests. Test real syscalls only in Integration Tests with short timeouts (`5–20 ms`). |
| **Precompiled 3rd-Party Libraries** (`Boost.Asio`, `gRPC`, `librdkafka`, `libcurl`) | Internally linked against `std::chrono::steady_clock` and OS reactors inside `.so`/`.a` binaries. | If the library accepts custom clock traits (e.g., `boost::asio::basic_waitable_timer<sys::steady_clock>`), bind it to `sys::steady_clock`. Otherwise wrap behind an adapter concept and use a stateful Fake in Component Tests. |
| **C++20 `std::atomic::wait`** | Untimed OS futex wait; reads no clock and wakes strictly on `atomic::notify_*`. | Drive wakeups via explicit state transitions + `notify_all()`, aligned with `std::latch`. |
| **Measurement code** (benchmarks, latency probes, `clock_gettime`, `rdtsc`, `std::chrono::steady_clock` used to *measure*) | Its job is to read real time; a virtual clock would make every measurement zero. | Exempt from `sys::`: call the real clock directly and keep it out of domain code. Unit-test the statistics on recorded samples; check the timing itself only in Integration runs. |

### Rule 3: Align Concurrent Races with `std::latch`
* When testing concurrent paths (e.g., `close()` racing against `onFrameReceived()`), use `std::latch` or `std::barrier` to force worker threads to collide at the critical section deterministically instead of relying on timing luck.

---

## 5. Reference Blueprint: Virtual Clock & Component Test Harness

```cpp check
#include <atomic>
#include <cassert>
#include <cstddef>
#include <chrono>
#include <concepts>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <optional>
#include <span>
#include <thread>
#include <type_traits>
#include <utility>
#include <vector>

#include <gmock/gmock.h>
#include <gtest/gtest.h>

// ============================================================================
// 1. Virtual Clock & Condition Variable Extension (Test Builds Only)
// ============================================================================
// Locking rules that make this race-free:
//  * All clock state lives under one global mutex, clock_state::mtx.
//  * A waiter evaluates its predicate / deadline while holding BOTH the caller's
//    lock and clock_state::mtx, then waits on a condition_variable_any that
//    releases both atomically. So advance_by() and notify_*() (which take
//    clock_state::mtx) can never fire between "checked" and "blocked".
//  * The waiter count changes under clock_state::mtx in that same critical
//    section, so wait_for_waiters(N) returning true means N threads are blocked.
// Lock order: caller's mutex -> clock_state::mtx (re-acquired via std::lock).
namespace testing_std_extension {

namespace detail {
struct clock_state {
    static inline std::atomic<int64_t> now_ns{0};
    static inline std::size_t waiters{0};                 // guarded by mtx
    static inline std::mutex mtx;
    static inline std::condition_variable_any clock_cv;   // advance_* and notify_*
    static inline std::condition_variable waiter_cv;      // waiters changed
};

// Counts the current thread as parked. Construct and destroy while holding clock_state::mtx.
struct waiter_guard {
    waiter_guard()  { ++clock_state::waiters; clock_state::waiter_cv.notify_all(); }
    ~waiter_guard() { --clock_state::waiters; clock_state::waiter_cv.notify_all(); }
    waiter_guard(const waiter_guard&) = delete;
    waiter_guard& operator=(const waiter_guard&) = delete;
};

// The caller's lock plus clock_state::mtx, released and re-acquired together.
template <typename Lock>
struct both_locks {
    Lock& user;
    std::unique_lock<std::mutex>& clk;
    void lock()   { std::lock(user, clk); }
    void unlock() { clk.unlock(); user.unlock(); }
};
} // namespace detail

namespace chrono {
class steady_clock {
public:
    using rep = int64_t;
    using period = std::nano;
    using duration = std::chrono::duration<rep, period>;
    using time_point = std::chrono::time_point<steady_clock>;
    static constexpr bool is_steady = true;

    static time_point now() noexcept {
        return time_point{duration{detail::clock_state::now_ns.load(std::memory_order_acquire)}};
    }

    static void advance_by(duration delta) {
        std::lock_guard lock{detail::clock_state::mtx};
        detail::clock_state::now_ns.fetch_add(delta.count(), std::memory_order_release);
        detail::clock_state::clock_cv.notify_all();
    }

    static void advance_to(time_point target) {
        std::lock_guard lock{detail::clock_state::mtx};
        if (target > now()) {
            detail::clock_state::now_ns.store(target.time_since_epoch().count(), std::memory_order_release);
            detail::clock_state::clock_cv.notify_all();
        }
    }

    // Blocks (on the real clock, bounded) until `expected` threads are parked in
    // a sys:: wait. Infrastructure only: tests never wait on wall-clock time themselves.
    static bool wait_for_waiters(std::size_t expected,
                                 std::chrono::milliseconds safety_timeout = std::chrono::milliseconds{200}) {
        std::unique_lock lock{detail::clock_state::mtx};
        return detail::clock_state::waiter_cv.wait_for(lock, safety_timeout, [&] {
            return detail::clock_state::waiters >= expected;
        });
    }

    // State is process-global: call from every fixture's SetUp().
    static void reset() {
        std::lock_guard lock{detail::clock_state::mtx};
        assert(detail::clock_state::waiters == 0 && "a thread is still parked on the virtual clock");
        detail::clock_state::now_ns.store(0, std::memory_order_release);
    }
};
} // namespace chrono

namespace detail {
// now() + rel, rounded up and saturated so duration::max() means "forever".
template <typename Rep, typename Period>
chrono::steady_clock::time_point deadline_after(const std::chrono::duration<Rep, Period>& rel) {
    using clk = chrono::steady_clock;
    const auto now = clk::now();
    if (rel <= rel.zero()) return now;
    if (rel >= std::chrono::duration_cast<std::chrono::duration<Rep, Period>>(clk::time_point::max() - now))
        return clk::time_point::max();
    return now + std::chrono::ceil<clk::duration>(rel);
}
} // namespace detail

// Works with any BasicLockable (std::unique_lock<std::mutex> included).
// Only the predicate overloads exist: domain code using the cv_status overloads
// fails to compile in test builds instead of silently using the real clock.
class condition_variable_any {
public:
    // The virtual clock wakes every waiter; spurious wakeups are legal and each
    // waiter re-checks its own predicate.
    void notify_one() noexcept { notify_all(); }
    void notify_all() noexcept {
        std::lock_guard lock{detail::clock_state::mtx};
        detail::clock_state::clock_cv.notify_all();
    }

    template <typename Lock, typename Predicate>
    void wait(Lock& lock, Predicate pred) {
        std::unique_lock clk{detail::clock_state::mtx};
        detail::both_locks<Lock> both{lock, clk};
        detail::waiter_guard parked;
        while (!pred()) detail::clock_state::clock_cv.wait(both);
    }

    template <typename Lock, typename Duration, typename Predicate>
    bool wait_until(Lock& lock,
                    const std::chrono::time_point<chrono::steady_clock, Duration>& deadline,
                    Predicate pred) {
        std::unique_lock clk{detail::clock_state::mtx};
        detail::both_locks<Lock> both{lock, clk};
        detail::waiter_guard parked;
        while (!pred()) {
            if (chrono::steady_clock::now() >= deadline) return pred();
            detail::clock_state::clock_cv.wait(both);
        }
        return true;
    }

    template <typename Lock, typename Rep, typename Period, typename Predicate>
    bool wait_for(Lock& lock, const std::chrono::duration<Rep, Period>& rel_time, Predicate pred) {
        return wait_until(lock, detail::deadline_after(rel_time), std::move(pred));
    }
};

// Same implementation; std::condition_variable's unique_lock<mutex> is one BasicLockable.
using condition_variable = condition_variable_any;

namespace this_thread {
template <typename Duration>
void sleep_until(const std::chrono::time_point<chrono::steady_clock, Duration>& deadline) {
    std::unique_lock clk{detail::clock_state::mtx};
    detail::waiter_guard parked;
    detail::clock_state::clock_cv.wait(clk, [&] { return chrono::steady_clock::now() >= deadline; });
}

template <typename Rep, typename Period>
void sleep_for(const std::chrono::duration<Rep, Period>& rel_time) {
    sleep_until(detail::deadline_after(rel_time));
}

using std::this_thread::get_id;
using std::this_thread::yield;
} // namespace this_thread

} // namespace testing_std_extension

// Production vs. test switch (one header, e.g. sys/time.hpp)
namespace sys {
#ifdef UNIT_TEST_BUILD
using steady_clock = testing_std_extension::chrono::steady_clock;
using condition_variable = testing_std_extension::condition_variable;
using condition_variable_any = testing_std_extension::condition_variable_any;
namespace this_thread = testing_std_extension::this_thread;
#else
using steady_clock = std::chrono::steady_clock;
using condition_variable = std::condition_variable;
using condition_variable_any = std::condition_variable_any;
namespace this_thread = std::this_thread;
#endif
} // namespace sys

// ============================================================================
// 2. Domain Concepts & Zero-Cost Component
// ============================================================================
template <typename T>
concept TransportLike = requires(T t, std::span<const uint8_t> data) {
    { t.send(data) } -> std::same_as<bool>;
    { t.pollReceive() } -> std::same_as<std::optional<std::vector<uint8_t>>>;
};

template <typename T>
concept SubscriberLike = requires(T s, std::span<const uint8_t> payload) {
    { s.onMessage(payload) } -> std::same_as<void>;
    { s.onTimeout() } -> std::same_as<void>;
};

template <typename Transport, typename Subscriber>
    requires TransportLike<std::remove_reference_t<Transport>> &&
             SubscriberLike<std::remove_reference_t<Subscriber>>
class RequestTracker {
public:
    template <typename T, typename S>
    RequestTracker(T&& transport, S&& subscriber, sys::steady_clock::duration timeout)
        : m_transport(std::forward<T>(transport))
        , m_subscriber(std::forward<S>(subscriber))
        , m_timeout(timeout)
    {}

    void sendRequest(std::span<const uint8_t> req) {
        std::lock_guard lock{m_mtx};
        m_transport.send(req);
        m_pending = true;
    }

    // Worker method using sys::condition_variable::wait_for
    void awaitResponse() {
        std::unique_lock lock{m_mtx};
        const bool got_reply = m_cv.wait_for(lock, m_timeout, [&] { return !m_pending; });
        if (!got_reply && m_pending) {
            m_pending = false;
            m_subscriber.onTimeout();
        }
    }

private:
    Transport m_transport;
    Subscriber m_subscriber;
    sys::steady_clock::duration m_timeout;
    std::mutex m_mtx;
    sys::condition_variable m_cv;
    bool m_pending{false};
};

template <typename T, typename S, typename D>
RequestTracker(T&&, S&&, D) -> RequestTracker<T, S>;

// ============================================================================
// 3. Test Doubles & Component Test
// ============================================================================
namespace TestDoubles {

struct FakeTransport {
    std::vector<std::vector<uint8_t>> tx_log;

    bool send(std::span<const uint8_t> data) {
        tx_log.emplace_back(data.begin(), data.end());
        return true;
    }

    std::optional<std::vector<uint8_t>> pollReceive() { return std::nullopt; }
};

struct MockSubscriber {
    MOCK_METHOD(void, onMessage, (std::span<const uint8_t> payload));
    MOCK_METHOD(void, onTimeout, ());
};

} // namespace TestDoubles

class RequestTrackerComponentTest : public ::testing::Test {
protected:
    void SetUp() override { sys::steady_clock::reset(); }  // clock state is process-global
};

TEST_F(RequestTrackerComponentTest, FiresTimeoutDeterministicallyWhenVirtualClockAdvances) {
    using namespace std::chrono_literals;

    TestDoubles::FakeTransport transport;
    ::testing::StrictMock<TestDoubles::MockSubscriber> subscriber;
    RequestTracker sut{transport, subscriber, 30s};

    const std::vector<uint8_t> payload{0xAA, 0xBB};
    sut.sendRequest(payload);

    EXPECT_CALL(subscriber, onTimeout()).Times(1);

    std::jthread worker([&] { sut.awaitResponse(); });

    // 1. Wait until the worker is blocked inside sys::condition_variable::wait_for
    const bool parked = sys::steady_clock::wait_for_waiters(1);

    // 2. Advance virtual clock by 30s (no real sleep). Advance before asserting:
    //    a failed ASSERT returns early and ~jthread would join a worker that
    //    nothing ever wakes.
    sys::steady_clock::advance_by(30s);
    ASSERT_TRUE(parked);
}
```

---

## 6. Build & Sanitizer Hygiene (CMake)

Component tests running real multi-class interactions and concurrency **must** be executed under sanitizers in CI to catch data races and lifetime bugs that pass functional assertions:

```cmake
# Top-level CMakeLists.txt, BEFORE any add_library/add_executable/add_subdirectory:
# add_compile_options() only affects targets created after it, and every library
# linked into the test binary must be instrumented too (TSan especially).
set(SANITIZER "" CACHE STRING "Sanitizer set: address,undefined | thread | empty for none")
if(SANITIZER)
    add_compile_options(-fsanitize=${SANITIZER} -fno-omit-frame-pointer -g)
    add_link_options(-fsanitize=${SANITIZER})
endif()

# Domain sources built twice: once for production, once with the virtual clock.
add_library(domain      src/request_tracker.cpp)
add_library(domain_test src/request_tracker.cpp)
target_compile_definitions(domain_test PUBLIC UNIT_TEST_BUILD=1)   # independent of sanitizers

add_executable(my_tests test/request_tracker_test.cpp)
target_link_libraries(my_tests PRIVATE domain_test GTest::gmock_main)  # never `domain`

# CI: one build dir per sanitizer set (ASan and TSan cannot be combined):
#   cmake -B build-asan -DSANITIZER=address,undefined
#   cmake -B build-tsan -DSANITIZER=thread
```

---

## 7. Review Checklist for C++ Test Suites

- [ ] **No raw sleeps or wall-clock calls in tests**: `std::this_thread::sleep_for` and `std::chrono::steady_clock::now()` are banned in `*_test.cpp`.
- [ ] **Domain waits routed through `sys::`**: Production code uses `sys::steady_clock`, `sys::condition_variable`, and `sys::this_thread` so `advance_by()` / `advance_to()` controls timeouts without runtime overhead in release builds.
- [ ] **Hard OS / 3rd-party boundaries isolated**: `epoll`/`select`/`poll`, `std::atomic::wait`, and precompiled 3rd-party libraries (Boost, gRPC) are wrapped behind concepts + stateful Fakes rather than assumed to obey `sys::steady_clock`.
- [ ] **No production virtuals added for testing**: Boundaries use concepts + CTAD reference binding (`T&`) or static traits (`family_of_t`).
- [ ] **Stateful boundaries use Fakes, not Mocks**: Transports, queues, and storage are implemented as clean in-memory Fakes; `StrictMock` is reserved for observers/callbacks and transient fault injection.
- [ ] **Virtual clock reset per test**: every fixture using `sys::` time calls `sys::steady_clock::reset()` in `SetUp()`, and advances the clock before any `ASSERT_*` that could leave a parked worker un-woken.
- [ ] **One clock per binary**: everything linked into a test binary that uses `sys::` is compiled with `UNIT_TEST_BUILD`; `UNIT_TEST_BUILD` does not depend on the sanitizer option.
- [ ] **Measurement code exempt**: benchmarks and latency probes read the real clock directly and are not routed through `sys::`.
- [ ] **Sanitizer coverage**: Test binaries compile and pass cleanly under both `ASan+UBSan` and `TSan`, with sanitizer flags set before any target is defined.