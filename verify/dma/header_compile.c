#include "harris_accel.h"

int main(void) {
  harris_output output = {0};
  harris_accel_request request = {0};
  request.output = &output;
  return (sizeof(output) % 8u) != 0u || request.output != &output;
}
