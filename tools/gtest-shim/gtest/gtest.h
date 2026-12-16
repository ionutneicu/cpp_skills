// Compile-only stand-in for GoogleTest, used by scripts/check-examples.sh when
// no system GoogleTest is installed. It declares enough of the API for skill
// examples to type-check (TEST, TEST_F, EXPECT_*/ASSERT_*, EXPECT_CALL chains,
// StrictMock/NiceMock/NaggyMock with deleted copy/move like the real ones).
// It does NOT implement expectations or actions: never use it to judge whether
// a test passes. Install GoogleTest (libgtest-dev libgmock-dev) for that.
#pragma once
#include <functional>
#include <utility>
#include <vector>

namespace testing {

template <class M> struct StrictMock : M {
    StrictMock() = default;
    StrictMock(const StrictMock&) = delete;
    StrictMock(StrictMock&&) = delete;
};
template <class M> struct NiceMock : M {
    NiceMock() = default;
    NiceMock(const NiceMock&) = delete;
    NiceMock(NiceMock&&) = delete;
};
template <class M> struct NaggyMock : M {
    NaggyMock() = default;
    NaggyMock(const NaggyMock&) = delete;
    NaggyMock(NaggyMock&&) = delete;
};

struct ExpectationStub {
    template <class A> ExpectationStub& WillOnce(A&&) { return *this; }
    template <class A> ExpectationStub& WillRepeatedly(A&&) { return *this; }
    ExpectationStub& Times(int) { return *this; }
};
template <class T> int Return(T&&) { return 0; }
inline int Return() { return 0; }
struct InSequence { InSequence() {} ~InSequence() {} };  // non-trivial, like the real one (no unused-variable warning)

class Test {
public:
    virtual ~Test() = default;
protected:
    virtual void SetUp() {}
    virtual void TearDown() {}
public:
    virtual void TestBody() = 0;
    void Run() { SetUp(); TestBody(); TearDown(); }
};

namespace shim {
inline std::vector<std::function<void()>>& registry() {
    static std::vector<std::function<void()>> r;
    return r;
}
struct Register { explicit Register(std::function<void()> f) { registry().push_back(std::move(f)); } };
} // namespace shim

} // namespace testing

#define TEST(Suite, Name)                                                            \
    struct Suite##_##Name##_Test : ::testing::Test { void TestBody() override; };     \
    static ::testing::shim::Register Suite##_##Name##_reg{[] { Suite##_##Name##_Test t; t.Run(); }}; \
    void Suite##_##Name##_Test::TestBody()

#define TEST_F(Fixture, Name)                                                        \
    struct Fixture##_##Name##_Test : Fixture { void TestBody() override; };           \
    static ::testing::shim::Register Fixture##_##Name##_reg{[] { Fixture##_##Name##_Test t; t.Run(); }}; \
    void Fixture##_##Name##_Test::TestBody()

#define EXPECT_TRUE(x)  ((void)(x))
#define EXPECT_FALSE(x) ((void)(x))
#define EXPECT_EQ(a, b) ((void)((a) == (b)))
#define ASSERT_TRUE(x)  do { if (!(x)) return; } while (0)
#define ASSERT_FALSE(x) do { if (x) return; } while (0)
#define ASSERT_EQ(a, b) do { if (!((a) == (b))) return; } while (0)
