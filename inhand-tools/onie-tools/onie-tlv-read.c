/*
 * Standalone ONIE TlvInfo v1 reader (spec-strict, independent of ONIE source).
 * Cross-verifies Path B (Python) output.
 * Build: aarch64-oe-linux-gcc -O2 -Wall -o onie-tlv-read onie-tlv-read.c
 */
#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <stdlib.h>
#include <errno.h>
#include <unistd.h>
#include <glob.h>

#define EEPROM_SIZE     256
#define HEADER_MAGIC    "TlvInfo\0"
#define HEADER_MAGIC_LEN 8
#define HEADER_VER      0x01
#define CRC_TLV_TYPE    0xFE

static const struct {
    uint8_t type;
    const char *name;
} tlv_names[] = {
    {0x21, "Product Name"},
    {0x22, "Part Number"},
    {0x23, "Serial Number"},
    {0x24, "Base MAC Address"},
    {0x25, "Manufacture Date"},
    {0x26, "Device Version"},
    {0x27, "Label Revision"},
    {0x28, "Platform Name"},
    {0x29, "ONIE Version"},
    {0x2A, "MAC Address Count"},
    {0x2B, "Manufacturer"},
    {0x2C, "Manufacture Country"},
    {0x2D, "Vendor Name"},
    {0x2E, "Diag Version"},
    {0x2F, "Service Tag"},
    {0xFD, "Vendor Extension"},
    {0xFE, "CRC-32"},
};

static const char *lookup_name(uint8_t t) {
    for (size_t i = 0; i < sizeof(tlv_names)/sizeof(tlv_names[0]); i++)
        if (tlv_names[i].type == t) return tlv_names[i].name;
    return "Unknown";
}

/* CRC-32 (zlib/gzip, poly 0xEDB88320, init 0xFFFFFFFF, xorout 0xFFFFFFFF) */
static uint32_t crc32_calc(const uint8_t *buf, size_t len) {
    uint32_t crc = 0xFFFFFFFF;
    for (size_t i = 0; i < len; i++) {
        crc ^= buf[i];
        for (int j = 0; j < 8; j++)
            crc = (crc >> 1) ^ (0xEDB88320 & -(crc & 1));
    }
    return ~crc;
}

static void print_value(uint8_t t, const uint8_t *v, uint8_t len) {
    if (t == 0x24 && len == 6) {  /* MAC */
        for (int i = 0; i < 6; i++)
            printf("%02X%s", v[i], i < 5 ? ":" : "");
    } else if (t == 0x26 && len == 1) {  /* Device Ver */
        printf("0x%02X", v[0]);
    } else if (t == 0x2A && len == 2) {  /* MAC count u16 BE */
        printf("%u", (v[0] << 8) | v[1]);
    } else {
        int ascii = 1;
        for (int i = 0; i < len; i++)
            if (v[i] < 0x20 || v[i] > 0x7e) { ascii = 0; break; }
        if (ascii) {
            printf("%.*s", len, v);
        } else {
            for (int i = 0; i < len; i++) printf("%02x", v[i]);
        }
    }
}

static const char *json_key(uint8_t t) {
    /* Map TLV type to lower_snake_case JSON key */
    switch (t) {
        case 0x21: return "product_name";
        case 0x22: return "part_number";
        case 0x23: return "serial_number";
        case 0x24: return "base_mac_address";
        case 0x25: return "manufacture_date";
        case 0x26: return "device_version";
        case 0x27: return "label_revision";
        case 0x28: return "platform_name";
        case 0x29: return "onie_version";
        case 0x2A: return "mac_address_count";
        case 0x2B: return "manufacturer";
        case 0x2C: return "manufacture_country";
        case 0x2D: return "vendor_name";
        case 0x2E: return "diag_version";
        case 0x2F: return "service_tag";
        case 0xFD: return "vendor_extension";
        default:   return NULL;
    }
}

static const char *find_eeprom(void) {
    static char path[256];
    glob_t g;
    if (glob("/sys/bus/i2c/devices/*-0050", 0, NULL, &g) != 0) return NULL;
    for (size_t i = 0; i < g.gl_pathc; i++) {
        char link[256], target[512];
        snprintf(link, sizeof(link), "%s/of_node", g.gl_pathv[i]);
        ssize_t n = readlink(link, target, sizeof(target) - 1);
        if (n <= 0) continue;
        target[n] = '\0';
        if (strstr(target, "/i2c@2010000/eeprom@50")) {
            snprintf(path, sizeof(path), "%s/eeprom", g.gl_pathv[i]);
            globfree(&g);
            return path;
        }
    }
    globfree(&g);
    return NULL;
}

static void usage(const char *prog) {
    fprintf(stderr,
        "Usage: %s [--json] [<eeprom-path>]\n"
        "  Read ONIE TlvInfo EEPROM and print as human table (default) or JSON.\n"
        "  Auto-detects EEPROM via DT node i2c@2010000/eeprom@50; override with <eeprom-path>.\n", prog);
}

int main(int argc, char *argv[]) {
    int json_mode = 0;
    const char *path = NULL;
    for (int a = 1; a < argc; a++) {
        if (!strcmp(argv[a], "--json"))       json_mode = 1;
        else if (!strcmp(argv[a], "-h") ||
                 !strcmp(argv[a], "--help"))  { usage(argv[0]); return 0; }
        else                                    path = argv[a];
    }
    if (!path) path = find_eeprom();
    if (!path) { fprintf(stderr, "EEPROM sysfs not found\n"); return 1; }

    FILE *f = fopen(path, "rb");
    if (!f) { fprintf(stderr, "open %s: %s\n", path, strerror(errno)); return 1; }
    uint8_t data[EEPROM_SIZE];
    size_t n = fread(data, 1, EEPROM_SIZE, f);
    fclose(f);
    if (n < 16) { fprintf(stderr, "short read %zu bytes\n", n); return 1; }

    if (memcmp(data, HEADER_MAGIC, HEADER_MAGIC_LEN) != 0) {
        if (json_mode) printf("{\"error\":\"no ONIE TlvInfo header\"}\n");
        else fprintf(stderr, "bad magic: not ONIE TlvInfo\n");
        return 2;
    }
    if (data[HEADER_MAGIC_LEN] != HEADER_VER) {
        if (json_mode) printf("{\"error\":\"bad version 0x%02X\"}\n", data[HEADER_MAGIC_LEN]);
        else fprintf(stderr, "bad version 0x%02X\n", data[HEADER_MAGIC_LEN]);
        return 2;
    }

    uint16_t total_len = (data[9] << 8) | data[10];
    size_t end = 11 + total_len;
    if (end > n) { fprintf(stderr, "total_len %u exceeds data\n", total_len); return 2; }
    size_t payload_end = end - 6;  /* exclude CRC TLV */

    if (data[payload_end] != CRC_TLV_TYPE || data[payload_end + 1] != 4) {
        fprintf(stderr, "missing CRC TLV at offset %zu\n", payload_end); return 2;
    }
    uint32_t stored = ((uint32_t)data[payload_end+2] << 24) |
                      ((uint32_t)data[payload_end+3] << 16) |
                      ((uint32_t)data[payload_end+4] << 8)  |
                      (uint32_t)data[payload_end+5];
    uint32_t computed = crc32_calc(data, payload_end + 2);
    int crc_ok = (stored == computed);

    if (json_mode) {
        /* Collect and sort by type for consistent JSON output */
        struct { uint8_t t; const uint8_t *v; uint8_t len; } entries[64];
        int nent = 0;
        for (size_t i = 11; i + 2 <= payload_end && nent < 64; ) {
            uint8_t len = data[i+1];
            if (i + 2 + (size_t)len > payload_end) {
                printf("{\"error\":\"malformed TLV at offset %zu\"}\n", i);
                return 2;
            }
            entries[nent].t = data[i];
            entries[nent].len = len;
            entries[nent].v = &data[i+2];
            i += 2 + len;
            nent++;
        }
        /* Simple insertion sort by type */
        for (int a = 1; a < nent; a++)
            for (int b = a; b > 0 && entries[b-1].t > entries[b].t; b--) {
                typeof(entries[0]) tmp = entries[b]; entries[b] = entries[b-1]; entries[b-1] = tmp;
            }

        printf("{\"total_len\":%u,\"crc_ok\":%s,\"crc\":\"0x%08X\",\"fields\":{",
               total_len, crc_ok ? "true" : "false", stored);
        for (int a = 0; a < nent; a++) {
            const char *k = json_key(entries[a].t);
            char keybuf[24];
            if (!k) { snprintf(keybuf, sizeof keybuf, "unknown_0x%02X", entries[a].t); k = keybuf; }
            printf("%s\"%s\":\"", a ? "," : "", k);
            if (entries[a].t == 0x24 && entries[a].len == 6) {
                for (int i = 0; i < 6; i++) printf("%02X%s", entries[a].v[i], i<5?":":"");
            } else if (entries[a].t == 0x26 && entries[a].len == 1) {
                printf("0x%02X", entries[a].v[0]);
            } else if (entries[a].t == 0x2A && entries[a].len == 2) {
                printf("%u", (entries[a].v[0]<<8) | entries[a].v[1]);
            } else if (entries[a].t == 0xFD) {
                /* Vendor Extension is opaque binary (IANA PEN + vendor-defined
                 * sub-TLVs).  Emit as a lowercase hex string — the canonical
                 * JSON representation for byte arrays.  Avoids null bytes in
                 * the value that break downstream text tools (grep, sed) when
                 * IANA PEN like 36153 (0x00008D39) has leading zero bytes. */
                for (int i = 0; i < entries[a].len; i++)
                    printf("%02x", entries[a].v[i]);
            } else {
                for (int i = 0; i < entries[a].len; i++) {
                    uint8_t c = entries[a].v[i];
                    if (c == '"' || c == '\\') putchar('\\');
                    if (c >= 0x20 && c < 0x7f) putchar(c);
                    else printf("\\u%04X", c);
                }
            }
            printf("\"");
        }
        printf("}}\n");
    } else {
        printf("TlvInfo header ver=0x%02X total_len=%u\n", HEADER_VER, total_len);
        printf("CRC: stored=0x%08X computed=0x%08X %s\n",
               stored, computed, crc_ok ? "OK" : "MISMATCH");
        printf("\n%-6s%-24s%-5s%s\n", "Type", "Name", "Len", "Value");
        for (int i = 0; i < 78; i++) putchar('-');
        putchar('\n');

        for (size_t i = 11; i + 2 <= payload_end; ) {
            uint8_t t = data[i], len = data[i+1];
            if (i + 2 + (size_t)len > payload_end) {
                fprintf(stderr, "malformed TLV at offset %zu: len %u overruns payload end %zu\n",
                        i, len, payload_end);
                return 2;
            }
            printf("0x%02X  %-24s%-5u", t, lookup_name(t), len);
            print_value(t, &data[i+2], len);
            putchar('\n');
            i += 2 + len;
        }
    }

    return crc_ok ? 0 : 3;
}
