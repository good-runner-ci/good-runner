#include <errno.h>
#include <libproc.h>
#include <stdint.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/proc.h>
#include <sys/types.h>
#include <unistd.h>

/* Ask APFS for blocks private to this clone, not logical or shared bytes. */
int gr_private_bytes(const char *path, uint64_t *bytes) {
  struct attrlist attrs = {0};
  attrs.bitmapcount = ATTR_BIT_MAP_COUNT;
  attrs.commonattr = ATTR_CMN_RETURNED_ATTRS;
  attrs.forkattr = ATTR_CMNEXT_PRIVATESIZE;
  struct __attribute__((packed)) {
    uint32_t length;
    attribute_set_t returned;
    uint64_t private_size;
  } result = {0};
  if (getattrlist(path, &attrs, &result, sizeof(result),
                  FSOPT_ATTR_CMN_EXTENDED) != 0)
    return -1;
  if (!(result.returned.forkattr & ATTR_CMNEXT_PRIVATESIZE)) {
    errno = ENOTSUP;
    return -1;
  }
  *bytes = result.private_size;
  return 0;
}

/* proc_pidinfo supplies a stable identity for a PID before any signal. */
int gr_process_started(int pid, uint64_t *seconds, uint64_t *microseconds) {
  struct proc_bsdinfo info;
  int n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info));
  if (n != (int)sizeof(info))
    return -1;
  if (info.pbi_status == SZOMB) {
    errno = ESRCH;
    return -1;
  }
  *seconds = info.pbi_start_tvsec;
  *microseconds = info.pbi_start_tvusec;
  return 0;
}
