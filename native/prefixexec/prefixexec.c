/*
 * 让 "/usr/bin/env xxx" 形式的 shebang 在本应用前缀下也能跑。
 *
 * Android 没有 /usr/bin，内核解析 shebang 时会直接 ENOENT；此时任何在
 * 用户态拦截 execve 的库都只能拿到这个失败结果。做法是：先按原路径试一次，
 * 失败后自己读脚本首行，把解释器改写到 $WHALE_PREFIX/bin/ 再 exec。
 *
 * 官方 termux-exec 干的是同一件事，但它的 soname 写死了 com.termux 前缀，
 * 换包名后无法复用，所以这里自己实现。
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <stdio.h>

typedef int (*execve_t)(const char *, char *const[], char *const[]);

/* 把 /usr/bin/x 或 /bin/x 映射到 $WHALE_PREFIX/bin/x；其它路径原样返回 */
static const char *map_interp(const char *interp, char *buf, size_t n) {
  const char *p = getenv("WHALE_PREFIX");
  if (!p || !*p) return interp;
  if (strncmp(interp, "/usr/bin/", 9) == 0) {
    snprintf(buf, n, "%s/bin/%s", p, interp + 9);
    return buf;
  }
  if (strncmp(interp, "/bin/", 5) == 0) {
    snprintf(buf, n, "%s/bin/%s", p, interp + 5);
    return buf;
  }
  return interp;
}

/* 读脚本首行，取出 "#!解释器 [可选参数]" 中的解释器与首个参数 */
static int read_shebang(const char *path, char *interp, size_t ni,
                        char *arg, size_t na) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  char line[512];
  ssize_t r = read(fd, line, sizeof(line) - 1);
  close(fd);
  if (r <= 2 || line[0] != '#' || line[1] != '!') return -1;
  line[r] = '\0';
  char *s = line + 2;
  while (*s == ' ') s++;
  char *e = strpbrk(s, " \t\r\n");
  size_t len;
  if (e) {
    len = (size_t)(e - s);
    while (*e == ' ' || *e == '\t') e++;
    char *e2 = strpbrk(e, "\r\n");
    if (e2) *e2 = '\0';
    snprintf(arg, na, "%s", e);
  } else {
    len = strlen(s);
    arg[0] = '\0';
    char *e2 = strpbrk(s, "\r\n");
    if (e2) *e2 = '\0';
    len = strlen(s);
  }
  if (len == 0 || len >= ni) return -1;
  memcpy(interp, s, len);
  interp[len] = '\0';
  return 0;
}

int execve(const char *path, char *const argv[], char *const envp[]) {
  static execve_t real;
  if (!real) real = (execve_t)dlsym(RTLD_NEXT, "execve");

  char ibuf[4096];
  int rc = real(map_interp(path, ibuf, sizeof ibuf), argv, envp);
  if (rc != -1 || errno != ENOENT || !path) return rc;

  char interp[1024], sarg[512];
  if (read_shebang(path, interp, sizeof interp, sarg, sizeof sarg) != 0) {
    return -1;
  }
  char mbuf[4096];
  const char *mapped = map_interp(interp, mbuf, sizeof mbuf);
  if (mapped == interp) return -1; /* 无需改写（内核已经试过） */

  /* 组装新参数：解释器 [shebang 参数] 脚本 原参数... */
  size_t argc = 0;
  while (argv && argv[argc]) argc++;
  char **nargv = (char **)calloc(argc + 4, sizeof(char *));
  if (!nargv) { errno = ENOMEM; return -1; }
  size_t k = 0;
  nargv[k++] = (char *)mapped;
  if (sarg[0]) nargv[k++] = sarg;
  nargv[k++] = (char *)path;
  for (size_t i = 1; i < argc; i++) nargv[k++] = argv[i];
  nargv[k] = NULL;
  rc = real(mapped, nargv, envp);
  free(nargv);
  return rc;
}
