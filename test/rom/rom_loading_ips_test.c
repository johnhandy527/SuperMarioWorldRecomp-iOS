/* ROM-free verification of the ROM-loading identity gate and IPS patch
 * application used by the co-op cartridge path.
 *
 * Success cases that need the real dump cannot be exercised here: the
 * identity gate accepts only the exact US SMW SHA-256 (rom_identity.txt)
 * and CoopApplyPatch only a stock image with CRC32 0xB19ED489 producing
 * CRC32 0x05D84AE1. What IS verified ROM-free is the mechanics around
 * them: refusal naming (verdict + facts + player explanation), archive
 * detection, digests over header-stripped images, IPS record/RLE/extension
 * application via cp_patch_apply, and CoopApplyPatch rejecting (and not
 * mutating) any image that fails its CRC/size gates.
 */
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "content_pack.h"
#include "coop_patch.h"
#include "rom_identity.h"

/* rom_identity.txt: Super Mario World (USA) expected dump. */
static const char kSmwUsSha256[] =
    "0838e531fe22c077528febe14cb3ff7c492f1f5fa8de354192bdff7137c27f5b";
enum { kStockSize = 512 * 1024 };

static SnesRomVerdict check(const uint8_t *img, size_t len, SnesRomFacts *facts,
                            char *explain, size_t cap) {
    return snes_rom_identity_check_image(img, len, NULL, 0, kSmwUsSha256,
                                         "Super Mario World", NULL, facts,
                                         explain, cap);
}

static void test_identity_gate(void) {
    char explain[1024];
    SnesRomFacts facts;

    /* Missing/empty image is unreadable, never silently accepted. */
    assert(check(NULL, 0, &facts, explain, sizeof(explain)) ==
           kSnesRom_Unreadable);
    assert(check((const uint8_t *)"", 0, &facts, explain,
                 sizeof(explain)) == kSnesRom_Unreadable);

    /* An archive container is named as such, not hashed as a ROM. */
    static const uint8_t zip[] = {'P', 'K', 0x03, 0x04, 0, 0, 0, 0};
    assert(check(zip, sizeof(zip), &facts, explain,
                 sizeof(explain)) == kSnesRom_Archive);
    assert(facts.archive_kind && !strcmp(facts.archive_kind, "ZIP"));

    uint8_t *img = calloc(1, kStockSize);
    assert(img);

    /* A same-size wrong dump is refused with digests computed over the
     * header-stripped image and an explanation naming what is needed. */
    memset(explain, 0, sizeof(explain));
    assert(check(img, kStockSize, &facts, explain,
                 sizeof(explain)) == kSnesRom_Unknown);
    assert(strlen(facts.sha256_hex) == 64);
    assert(strlen(facts.crc32_hex) == 8);
    assert(strstr(explain, "Super Mario World") != NULL);
    assert(strstr(explain, "0838e531") != NULL);

    /* The same bytes behind a 512-byte copier header digest identically
     * (header stripped), so headered wrong dumps are still refused. */
    uint8_t *headered = malloc(kStockSize + 512);
    assert(headered);
    memset(headered, 0xEE, 512);
    memcpy(headered + 512, img, kStockSize);
    char sha512[65];
    memcpy(sha512, facts.sha256_hex, sizeof(sha512));
    assert(check(headered, kStockSize + 512, &facts, explain,
                 sizeof(explain)) == kSnesRom_Unknown);
    assert(!strcmp(facts.sha256_hex, sha512));
    free(headered);

    /* Truncated images are refused, not crashed on. */
    assert(check(img, 4096, &facts, explain, sizeof(explain)) !=
           kSnesRom_Ok);
    free(img);
}

static void test_ips_application(void) {
    enum { kSrcSize = 64 * 1024 };
    uint8_t *src = malloc(kSrcSize);
    assert(src);
    memset(src, 0xAA, kSrcSize);

    /* PATCH + normal record (3 bytes @0x10) + RLE record (4 x 0x7F @0x20)
     * + extension record (2 bytes @EOF+16) + EOF. */
    uint8_t ips[] = {'P', 'A', 'T', 'C', 'H',
                     0, 0, 0x10, 0, 3, 1, 2, 3,
                     0, 0, 0x20, 0, 0, 0, 4, 0x7F,
                     0x01, 0x00, 0x10, 0, 2, 0x11, 0x22,
                     'E', 'O', 'F'}; /* ext. record offset = 0x010010 = EOF+16 */

    uint8_t *target = NULL;
    size_t target_size = 0;
    char error[128];
    assert(cp_patch_apply(src, kSrcSize, ips, sizeof(ips), &target,
                          &target_size, error, sizeof(error)));
    assert(target_size == (size_t)kSrcSize + 16 + 2);
    assert(target[0x10] == 1 && target[0x11] == 2 && target[0x12] == 3);
    assert(target[0x20] == 0x7F && target[0x23] == 0x7F);
    assert(target[0x24] == 0xAA); /* RLE run ended at 0x24 */
    assert(target[kSrcSize + 16] == 0x11 && target[kSrcSize + 17] == 0x22);
    assert(target[kSrcSize] == 0); /* extension gap is zero-filled */
    /* Source image is preserved exactly. */
    assert(src[0x10] == 0xAA && src[kSrcSize - 1] == 0xAA);
    free(target);
    target = NULL;

    /* Bad magic and truncated patches fail without touching outputs. */
    uint8_t *sentinel = (uint8_t *)0x1;
    target = sentinel;
    target_size = 777;
    static const uint8_t bad_magic[] = {'N', 'O', 'P', 'E', 0, 0, 0, 0};
    assert(!cp_patch_apply(src, kSrcSize, bad_magic, sizeof(bad_magic),
                           &target, &target_size, error, sizeof(error)));
    assert(target == sentinel && target_size == 777);
    assert(!cp_patch_apply(src, kSrcSize, ips, sizeof(ips) - 5, &target,
                           &target_size, error, sizeof(error)));
    assert(target == sentinel && target_size == 777);
    free(src);
}

static void test_coop_patch_gate(void) {
    uint8_t *img = calloc(1, kStockSize);
    assert(img);
    uint8_t snapshot[16];
    memcpy(snapshot, img, sizeof(snapshot));

    /* Wrong CRC (not the stock dump): refused before the patch file is
     * even opened, image pointer/size/bytes unchanged. */
    uint8_t *rom = img;
    size_t size = kStockSize;
    assert(!CoopApplyPatch(&rom, &size, "recomp/coop/smw_coop.ips"));
    assert(rom == img && size == (size_t)kStockSize);
    assert(!memcmp(img, snapshot, sizeof(snapshot)));

    /* Wrong size: refused the same way. */
    size = 4096;
    uint8_t *rom2 = img;
    assert(!CoopApplyPatch(&rom2, &size, "recomp/coop/smw_coop.ips"));
    assert(rom2 == img && size == 4096);
    free(img);
}

int main(void) {
    test_identity_gate();
    test_ips_application();
    test_coop_patch_gate();
    puts("rom loading/IPS: identity refusal+explanation, archive detection, "
         "header-stripped digests, IPS record/RLE/extension apply, "
         "CoopApplyPatch CRC gate passed (ROM-free)");
    return 0;
}
