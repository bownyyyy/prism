#pragma once
#include <cstdint>
#include <vector>
namespace prism {
using Bytes = std::vector<uint8_t>;
bool Dpapi(bool open, const Bytes& input, const Bytes& entropy, Bytes* result);
void Scrub(Bytes& bytes);
}  // namespace prism
