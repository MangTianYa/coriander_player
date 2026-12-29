#include "my_application.h"

#include <malloc.h>

int main(int argc, char** argv) {
  // 限制 glibc malloc arena 数量（默认 8 * CPU 核数），避免 Rust Tokio 与 Flutter
  // 多线程池各自创建 64MB 独立 arena 导致 200MB+ 匿名内存残留无法归还 OS；
  // 同时降低 mmap/trim 阈值，使封面解码等大块临时缓冲区释放后立即 munmap 归还系统。
  mallopt(M_ARENA_MAX, 2);
  mallopt(M_MMAP_THRESHOLD, 128 * 1024);
  mallopt(M_TRIM_THRESHOLD, 128 * 1024);

  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
