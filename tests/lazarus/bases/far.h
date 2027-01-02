#pragma once
struct Far { virtual ~Far(); };
struct Near : Far {}; //= Near>Far
