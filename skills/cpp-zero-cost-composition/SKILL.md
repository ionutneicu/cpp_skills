---
name: cpp-zero-cost-composition
description: Architectural guidelines and code patterns for modern C++ (C++20/23) zero-cost composition using value semantics, concepts, external type traits, std::variant, and seamless GTest/GMock compatibility without virtual interfaces or heap allocations.
---

# C++ Zero-Cost Composition & GMock Compatibility

Use this skill when designing, refactoring, or unit-testing C++ subsystems composed of multiple collaborating components (e.g., `Device` composed of `Amplifier` + `PowerMeter`, `Channel` composed of `Socket` + `Codec`) where:
1. Runtime heap allocations (`std::unique_ptr`, `new`) and virtual dispatch (`vtable`) should be avoided.
2. Components belong to distinct hardware/protocol families that must never be mixed incompatibly.
3. Each family requires its own heterogeneous initialization configuration (`Config`).
4. Orchestrators must be 100% unit-testable with **GoogleTest / GoogleMock** (`StrictMock`, `InSequence`) without polluting production types.

---

## Core Architectural Rules

### 1. Separate Orchestration from Construction (Strict Dependency Inversion)
* **Never** pass `AnyConfig` (`std::variant`) or a factory into the core orchestrator class (`Device`).
* The orchestrator (`Device<CompA, CompB>`) must receive **already-constructed** dependencies via constructor injection.
* Keep `std::variant` dispatch and component instantiation isolated in an external **Factory function** (`createDevice(AnyConfig)`).

### 2. Use Non-Intrusive External Type Traits (`family_of_t`)
* Concrete component structs must remain pure value types with **zero** architectural metadata or base classes.
* Associate components with a zero-byte tag type (`struct FamilyA {};`) via an external primary template trait `family_of<T>`.

```cpp
template <typename T>
struct family_of;

template <typename T>
using family_of_t = typename family_of<std::remove_cvref_t<T>>::type;
```

### 3. Enforce Family Compatibility at Compile-Time via Relational Concepts
* Define individual behavioral concepts for each role (`ComponentALike`, `ComponentBLike`). Each role concept must require at least one operation the other role lacks; if the two concepts are identical, swapped arguments (`Orchestrator<CompB, CompA>`) still compile.
* Define a multi-parameter relational concept (`CompatiblePair<A, B>`) that verifies `std::same_as<family_of_t<A>, family_of_t<B>>`.
* Always strip references (`std::remove_reference_t<T>`) inside the concept constraints on the orchestrator so both value types (production) and reference types (GMock) satisfy the constraint.

### 4. Support Both Value Ownership (Prod) and Lvalue References (GMock) via CTAD
* GoogleMock classes containing `MOCK_METHOD` have **deleted copy and move constructors**.
* To allow injecting `testing::StrictMock<MockComp>` without pointers or heap allocation, declare the orchestrator's members using template type parameters (`CompA m_a;`) paired with a forwarding constructor and a Class Template Argument Deduction (CTAD) guide:
  * **Rvalue arguments (Production):** `Device{CompA{...}, CompB{...}}` deduces value types (`CompA`), storing them contiguously inline on the stack.
  * **Lvalue arguments (GTest/GMock):** `Device{mock_a, mock_b}` deduces lvalue reference types (`StrictMock<MockComp>&`), binding directly to the stack-allocated mock in the test fixture without moving or copying.
* **`StrictMock<M>` is its own type.** It derives from `M`, but template specializations do not follow inheritance, so `family_of<MockComp>` does **not** cover `StrictMock<MockComp>` and CTAD fails with a constraint error. In the test file, forward the trait through every GMock wrapper you use:
  ```cpp
  template <class M> struct family_of<::testing::StrictMock<M>> : family_of<M> {};
  template <class M> struct family_of<::testing::NiceMock<M>>   : family_of<M> {};
  template <class M> struct family_of<::testing::NaggyMock<M>>  : family_of<M> {};
  ```
  Write the `static_assert` checks against the type CTAD actually deduces (`StrictMock<MockComp>&`), not the bare mock.

### 5. Isolate Sub-Configurations per Component
* Each family defines a parent `Config` struct containing strictly scoped sub-configs (e.g., `struct Config { CompAConfig a; CompBConfig b; };`).
* `CompA` only accepts `CompAConfig`; `CompB` only accepts `CompBConfig`. Neither component sees the other's configuration fields.
* Use `using AnyConfig = std::variant<FamilyA::Config, FamilyB::Config, ...>;` so the active configuration type **is** the family selector—making mismatched `(FamilyA, ConfigB)` states unrepresentable.

---

## Reference Blueprint

```cpp check
#include <concepts>
#include <cstdint>
#include <string>
#include <type_traits>
#include <utility>
#include <variant>

// ============================================================================
// 1. External Type Traits & Relational Concepts
// ============================================================================
template <typename T>
struct family_of;

template <typename T>
using family_of_t = typename family_of<std::remove_cvref_t<T>>::type;

template <typename T>
concept HasFamily = requires { typename family_of_t<T>; };

// Role concepts must differ: A is the only role that can calibrate.
template <typename T>
concept ComponentALike = HasFamily<T> && requires(T a) {
    { a.turnOn() } -> std::same_as<bool>;
    { a.calibrate() } -> std::same_as<bool>;
};

template <typename T>
concept ComponentBLike = HasFamily<T> && requires(T b) {
    { b.turnOn() } -> std::same_as<bool>;
};

template <typename A, typename B>
concept CompatiblePair =
    ComponentALike<std::remove_reference_t<A>> &&
    ComponentBLike<std::remove_reference_t<B>> &&
    std::same_as<family_of_t<A>, family_of_t<B>>;

// ============================================================================
// 2. Orchestrator (Zero-Cost Value / Reference Composition)
// ============================================================================
namespace Core
{
    template <typename CompA, typename CompB>
        requires CompatiblePair<CompA, CompB>
    class Orchestrator {
      private:
        CompA m_comp_a; // Value in production; lvalue reference (Mock&) in GTest
        CompB m_comp_b;

      public:
        template <typename A, typename B>
            requires std::constructible_from<CompA, A> && std::constructible_from<CompB, B>
        Orchestrator(A&& a, B&& b)
            : m_comp_a(std::forward<A>(a))
            , m_comp_b(std::forward<B>(b))
        {}

        bool turnOn() {
            return m_comp_a.turnOn() && m_comp_a.calibrate() && m_comp_b.turnOn();
        }
    };

    // CTAD guide: rvalues deduce values; lvalues deduce references
    template <typename A, typename B>
    Orchestrator(A&&, B&&) -> Orchestrator<A, B>;
}

// ============================================================================
// 3. Concrete Families & Isolated Configurations
// ============================================================================
struct FamilyAlpha {};
struct FamilyBeta  {};

namespace Alpha {
    struct ConfigA { std::string port; int gain; };
    struct ConfigB { std::string port; uint32_t samples; };
    struct Config  { ConfigA a; ConfigB b; };

    struct CompA {
        explicit CompA(ConfigA cfg) : m_cfg(std::move(cfg)) {}
        bool turnOn() { return true; }
        bool calibrate() { return m_cfg.gain > 0; }
      private:
        ConfigA m_cfg;
    };

    struct CompB {
        explicit CompB(ConfigB cfg) : m_cfg(std::move(cfg)) {}
        bool turnOn() { return true; }
      private:
        ConfigB m_cfg;
    };
}

namespace Beta {
    struct ConfigA { uint32_t can_id; };
    struct ConfigB { uint32_t can_id; bool crc; };
    struct Config  { ConfigA a; ConfigB b; };

    struct CompA {
        explicit CompA(ConfigA cfg) : m_cfg(cfg) {}
        bool turnOn() { return true; }
        bool calibrate() { return true; }
      private:
        ConfigA m_cfg;
    };

    struct CompB {
        explicit CompB(ConfigB cfg) : m_cfg(cfg) {}
        bool turnOn() { return true; }
      private:
        ConfigB m_cfg;
    };
}

template <> struct family_of<Alpha::CompA> { using type = FamilyAlpha; };
template <> struct family_of<Alpha::CompB> { using type = FamilyAlpha; };
template <> struct family_of<Beta::CompA>  { using type = FamilyBeta; };
template <> struct family_of<Beta::CompB>  { using type = FamilyBeta; };

// ============================================================================
// 4. Runtime Boundary: AnyConfig -> Factory -> AnyOrchestrator
// ============================================================================
namespace Core
{
    using AlphaOrchestrator = Orchestrator<Alpha::CompA, Alpha::CompB>;
    using BetaOrchestrator  = Orchestrator<Beta::CompA, Beta::CompB>;

    using AnyOrchestrator = std::variant<AlphaOrchestrator, BetaOrchestrator>;
    using AnyConfig       = std::variant<Alpha::Config, Beta::Config>;

    template <typename>
    inline constexpr bool dependent_false = false;

    inline AnyOrchestrator createOrchestrator(AnyConfig cfg) {
        return std::visit([](auto&& c) -> AnyOrchestrator {
            using CfgT = std::remove_cvref_t<decltype(c)>;
            if constexpr (std::same_as<CfgT, Alpha::Config>) {
                return AlphaOrchestrator{
                    Alpha::CompA{std::move(c.a)},
                    Alpha::CompB{std::move(c.b)}
                };
            } else if constexpr (std::same_as<CfgT, Beta::Config>) {
                return BetaOrchestrator{
                    Beta::CompA{std::move(c.a)},
                    Beta::CompB{std::move(c.b)}
                };
            } else {
                // Adding a config to AnyConfig without a branch here is a compile error,
                // not a lambda that falls off the end.
                static_assert(dependent_false<CfgT>, "createOrchestrator: unhandled AnyConfig alternative");
            }
        }, std::move(cfg));
    }
}
```

---

## GTest / GMock Unit Test Pattern

In test files (`*_test.cpp`), define mock classes with `MOCK_METHOD` (no `override` keyword needed) and register them under a `MockFamily` tag. Production headers remain completely unaware of GTest/GMock.

```cpp check
#include <gmock/gmock.h>
#include <gtest/gtest.h>

namespace TestMocks
{
    struct MockFamily {};

    struct MockCompA {
        MOCK_METHOD(bool, turnOn, ());
        MOCK_METHOD(bool, calibrate, ());
    };

    struct MockCompB {
        MOCK_METHOD(bool, turnOn, ());
    };
}

template <> struct family_of<TestMocks::MockCompA> { using type = TestMocks::MockFamily; };
template <> struct family_of<TestMocks::MockCompB> { using type = TestMocks::MockFamily; };

// StrictMock<M> / NiceMock<M> are distinct types: forward the trait to M,
// otherwise CTAD below fails with a constraint error.
template <class M> struct family_of<::testing::StrictMock<M>> : family_of<M> {};
template <class M> struct family_of<::testing::NiceMock<M>>   : family_of<M> {};

// Compile-time checks
static_assert(CompatiblePair<Alpha::CompA, Alpha::CompB>);
static_assert(!CompatiblePair<Alpha::CompA, Beta::CompB>);   // cross-family
static_assert(!CompatiblePair<Alpha::CompB, Alpha::CompA>);  // roles swapped
// Assert on the type CTAD deduces in the test, not on the bare mock:
static_assert(CompatiblePair<::testing::StrictMock<TestMocks::MockCompA>&,
                             ::testing::StrictMock<TestMocks::MockCompB>&>);

TEST(OrchestratorTest, TurnsOnComponentsInSequence) {
    ::testing::StrictMock<TestMocks::MockCompA> mock_a;
    ::testing::StrictMock<TestMocks::MockCompB> mock_b;

    // CTAD deduces Orchestrator<StrictMock<MockCompA>&, StrictMock<MockCompB>&>
    Core::Orchestrator sut{mock_a, mock_b};

    ::testing::InSequence seq;
    EXPECT_CALL(mock_a, turnOn()).WillOnce(::testing::Return(true));
    EXPECT_CALL(mock_a, calibrate()).WillOnce(::testing::Return(true));
    EXPECT_CALL(mock_b, turnOn()).WillOnce(::testing::Return(true));

    EXPECT_TRUE(sut.turnOn());
}
```

---

## Checklist When Applying This Pattern

- [ ] **No `virtual` destructors or methods** on domain components unless runtime plugin loading (`.so`/`.dll`) is explicitly required.
- [ ] **No `std::unique_ptr`** for internal composition; store components by value inside `Orchestrator` and store `Orchestrator` variants inside `std::variant`.
- [ ] **No `std::variant` inside `Orchestrator`**; keep `std::variant` strictly at the factory/application boundary (`AnyConfig` and `AnyOrchestrator`).
- [ ] **Verify CTAD & non-movable mocks**: Ensure forwarding constructor + deduction guide exist so `StrictMock` lvalues bind as references without invoking deleted move constructors.
- [ ] **Forward `family_of` through GMock wrappers**: `StrictMock<M>` / `NiceMock<M>` specializations delegate to `family_of<M>`, and the positive `static_assert` uses `StrictMock<M>&`.
- [ ] **Role concepts are distinguishable**: each role concept requires something the other lacks, so swapped arguments fail to compile.
- [ ] **Exhaustive factory**: the `std::visit` branch chain ends in `else static_assert(dependent_false<CfgT>)`.
- [ ] **Add negative `static_assert` tests**: Explicitly assert that cross-family pairs and swapped-role pairs fail `CompatiblePair`.