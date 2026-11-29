#define _FILE_OFFSET_BITS 64
#define _POSIX_C_SOURCE 200809L

#include <errno.h>
#include <fcntl.h>
#include <mtd/mtd-user.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>

static int is_all_ff(const uint8_t *buf, size_t len) {
    for (size_t i = 0; i < len; i++) {
        if (buf[i] != 0xFF) {
            return 0;
        }
    }
    return 1;
}

static ssize_t read_full(int fd, uint8_t *buf, size_t len) {
    size_t got = 0;
    while (got < len) {
        ssize_t r = read(fd, buf + got, len - got);
        if (r < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        if (r == 0) break;
        got += (size_t)r;
    }
    return (ssize_t)got;
}

static int pwrite_full(int fd, const uint8_t *buf, size_t len, off_t off) {
    size_t done = 0;
    while (done < len) {
        ssize_t w = pwrite(fd, buf + done, len - done, off + (off_t)done);
        if (w <= 0) {
            if (w < 0 && errno == EINTR) continue;
            return -1;
        }
        done += (size_t)w;
    }
    return 0;
}

static int pread_full(int fd, uint8_t *buf, size_t len, off_t off) {
    size_t done = 0;
    while (done < len) {
        ssize_t r = pread(fd, buf + done, len - done, off + (off_t)done);
        if (r <= 0) {
            if (r < 0 && errno == EINTR) continue;
            return -1;
        }
        done += (size_t)r;
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "Usage: %s <mtd_dev> <image_file>\n", argv[0]);
        return 2;
    }

    const char *mtd_path = argv[1];
    const char *img_path = argv[2];

    int mtd_fd = open(mtd_path, O_RDWR | O_SYNC);
    if (mtd_fd < 0) {
        perror("open mtd_dev");
        return 1;
    }

    struct mtd_info_user mtd;
    memset(&mtd, 0, sizeof(mtd));
    if (ioctl(mtd_fd, MEMGETINFO, &mtd) < 0) {
        perror("ioctl MEMGETINFO");
        close(mtd_fd);
        return 1;
    }

    if (mtd.erasesize != 131072 || mtd.writesize != 2048) {
        fprintf(stderr, "Unexpected MTD geometry on %s: size=%u erasesize=%u writesize=%u\n",
                mtd_path, mtd.size, mtd.erasesize, mtd.writesize);
        close(mtd_fd);
        return 1;
    }

    int img_fd = open(img_path, O_RDONLY);
    if (img_fd < 0) {
        perror("open image_file");
        close(mtd_fd);
        return 1;
    }

    struct stat st;
    if (fstat(img_fd, &st) < 0) {
        perror("fstat image_file");
        close(img_fd);
        close(mtd_fd);
        return 1;
    }
    uint64_t img_size = (uint64_t)st.st_size;
    if (img_size == 0) {
        fprintf(stderr, "Empty image file: %s\n", img_path);
        close(img_fd);
        close(mtd_fd);
        return 1;
    }

    uint8_t *ebuf = malloc(mtd.erasesize);
    uint8_t *vbuf = malloc(mtd.writesize);
    if (!ebuf || !vbuf) {
        fprintf(stderr, "malloc failed\n");
        free(ebuf);
        free(vbuf);
        close(img_fd);
        close(mtd_fd);
        return 1;
    }

    uint64_t remaining = img_size;
    uint64_t written_bytes = 0;
    uint64_t good_pebs_used = 0;
    uint64_t bad_pebs_skipped = 0;

    for (uint64_t off = 0; off < mtd.size; off += mtd.erasesize) {
        long long off64 = (long long)off;
        int bad = ioctl(mtd_fd, MEMGETBADBLOCK, &off64);
        if (bad < 0) {
            perror("ioctl MEMGETBADBLOCK");
            goto fail;
        }
        if (bad > 0) {
            printf("SKIP_BAD 0x%llx\n", (unsigned long long)off);
            bad_pebs_skipped++;
            continue;
        }

        struct erase_info_user ei;
        ei.start = (uint32_t)off;
        ei.length = mtd.erasesize;
        if (ioctl(mtd_fd, MEMERASE, &ei) < 0) {
            fprintf(stderr, "MEMERASE failed at 0x%llx: %s\n",
                    (unsigned long long)off, strerror(errno));
            goto fail;
        }

        if (remaining > 0) {
            memset(ebuf, 0xFF, mtd.erasesize);
            size_t to_read = remaining < mtd.erasesize ? (size_t)remaining : mtd.erasesize;
            ssize_t got = read_full(img_fd, ebuf, to_read);
            if (got != (ssize_t)to_read) {
                fprintf(stderr, "short read on image at remaining=%llu\n",
                        (unsigned long long)remaining);
                goto fail;
            }

            for (uint32_t p = 0; p < mtd.erasesize; p += mtd.writesize) {
                const uint8_t *page = ebuf + p;
                if (is_all_ff(page, mtd.writesize)) {
                    continue;
                }
                if (pwrite_full(mtd_fd, page, mtd.writesize, (off_t)(off + p)) < 0) {
                    fprintf(stderr, "pwrite failed at 0x%llx: %s\n",
                            (unsigned long long)(off + p), strerror(errno));
                    goto fail;
                }
                if (pread_full(mtd_fd, vbuf, mtd.writesize, (off_t)(off + p)) < 0) {
                    fprintf(stderr, "pread failed at 0x%llx: %s\n",
                            (unsigned long long)(off + p), strerror(errno));
                    goto fail;
                }
                if (memcmp(page, vbuf, mtd.writesize) != 0) {
                    fprintf(stderr, "verify mismatch at 0x%llx\n",
                            (unsigned long long)(off + p));
                    goto fail;
                }
            }

            written_bytes += (uint64_t)got;
            remaining -= (uint64_t)got;
            good_pebs_used++;
        }
    }

    if (remaining > 0) {
        fprintf(stderr, "Out of good PEBs on %s: %llu bytes remaining\n",
                mtd_path, (unsigned long long)remaining);
        goto fail;
    }

    printf("OK: written_bytes=%llu good_pebs_used=%llu bad_pebs_skipped=%llu\n",
           (unsigned long long)written_bytes,
           (unsigned long long)good_pebs_used,
           (unsigned long long)bad_pebs_skipped);

    free(ebuf);
    free(vbuf);
    close(img_fd);
    close(mtd_fd);
    return 0;

fail:
    free(ebuf);
    free(vbuf);
    close(img_fd);
    close(mtd_fd);
    return 1;
}
