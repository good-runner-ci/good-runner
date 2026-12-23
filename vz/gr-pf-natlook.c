#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

/* Darwin's pfioc_natlook ABI: four 16-byte addresses, four 4-byte port
 * unions, and four protocol bytes. The macOS SDK does not expose pfvar.h. */
struct natlook {
  uint8_t saddr[16], daddr[16], rsaddr[16], rdaddr[16];
  uint8_t sport[4], dport[4], rsport[4], rdport[4];
  uint8_t af, proto, proto_variant, direction;
};
_Static_assert(sizeof(struct natlook) == 84, "unexpected PF ABI");
#define GR_DIOCNATLOOK 0xc0544417UL
#define GR_PF_OUT 2

static int port(const char *text, uint8_t out[4]) {
  char *end;
  errno = 0;
  long value = strtol(text, &end, 10);
  if (errno || end == text || *end || value < 1 || value > 65535)
    return -1;
  uint16_t network = htons((uint16_t)value);
  memcpy(out, &network, sizeof(network));
  return 0;
}

int main(int argc, char **argv) {
  if (argc != 5) {
    fprintf(stderr,
            "usage: gr-pf-natlook PEER_IPV4 PEER_PORT LOCAL_IPV4 LOCAL_PORT\n");
    return 2;
  }
  struct natlook query = {0};
  if (inet_pton(AF_INET, argv[1], query.saddr) != 1 ||
      port(argv[2], query.sport) ||
      inet_pton(AF_INET, argv[3], query.daddr) != 1 ||
      port(argv[4], query.dport)) {
    fputs("invalid IPv4 address or port\n", stderr);
    return 2;
  }
  query.af = AF_INET;
  query.proto = IPPROTO_TCP;
  query.direction = GR_PF_OUT;
  int fd = open("/dev/pf", O_RDWR);
  if (fd < 0) {
    perror("open /dev/pf");
    return 1;
  }
  int result = ioctl(fd, GR_DIOCNATLOOK, &query);
  int saved = errno;
  close(fd);
  if (result < 0) {
    errno = saved;
    perror("DIOCNATLOOK");
    return 1;
  }
  char destination[INET_ADDRSTRLEN];
  if (!inet_ntop(AF_INET, query.rdaddr, destination, sizeof(destination))) {
    perror("inet_ntop");
    return 1;
  }
  uint16_t network;
  memcpy(&network, query.rdport, sizeof(network));
  printf("%s %u\n", destination, (unsigned)ntohs(network));
  return 0;
}
