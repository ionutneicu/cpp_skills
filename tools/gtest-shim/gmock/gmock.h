// Compile-only stand-in for GoogleMock. See gtest/gtest.h in this folder.
#pragma once
#include <gtest/gtest.h>

// MOCK_METHOD(ReturnType, Name, (Args...)) -> a plain member returning ReturnType{}.
#define MOCK_METHOD(R, N, A) R N A { return R(); }

// EXPECT_CALL(obj, call(args)) -> checks the call expression in an unevaluated context.
#define EXPECT_CALL(obj, call) ((void)sizeof(decltype((obj).call)*), ::testing::ExpectationStub{})
#define ON_CALL(obj, call)     ((void)sizeof(decltype((obj).call)*), ::testing::ExpectationStub{})
