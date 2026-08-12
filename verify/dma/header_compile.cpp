#include "harris_accel.h"

#include <type_traits>

static_assert(std::is_standard_layout_v<harris_output>);
static_assert(alignof(harris_output) == 8);

int main() {
  harris_output output{};
  return sizeof(output) % alignof(harris_output);
}
