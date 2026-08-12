#include "harris_reference.h"

#include <cstddef>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace {

bool read_pgm(const std::string& path, std::vector<std::uint8_t>& image) {
  std::ifstream stream(path, std::ios::binary);
  std::string magic;
  unsigned width = 0;
  unsigned height = 0;
  unsigned maximum = 0;
  if (!(stream >> magic >> width >> height >> maximum) || magic != "P5" ||
      width != harris::kImageWidth || height != harris::kImageHeight ||
      maximum != 255U) {
    return false;
  }
  stream.get();
  image.resize(harris::kImagePixels);
  return static_cast<bool>(stream.read(reinterpret_cast<char*>(image.data()),
                                       static_cast<std::streamsize>(image.size())));
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    std::cerr << "usage: harris_demo input-640x480.pgm\n";
    return 2;
  }
  std::vector<std::uint8_t> image;
  if (!read_pgm(argv[1], image)) {
    std::cerr << "invalid P5 VGA image\n";
    return 2;
  }
  const auto output = harris::harris_corner_detect_vga(image.data());
  std::cout << "count " << output.count << '\n';
  for (std::uint16_t i = 0; i < output.count; ++i) {
    std::cout << static_cast<double>(output.xy[2U * i]) /
                     harris::kCoordinateOne
              << ' '
              << static_cast<double>(output.xy[2U * i + 1U]) /
                     harris::kCoordinateOne
              << '\n';
  }
}

