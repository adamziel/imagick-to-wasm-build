#include <stdio.h>
#include <MagickWand/MagickWand.h>
int main() {
  MagickWandGenesis();
  const char* version = GetMagickVersion(NULL);
  printf("ImageMagick version: %s\n", version ? version : "unknown");
  MagickWandTerminus();
  return 0;
}
