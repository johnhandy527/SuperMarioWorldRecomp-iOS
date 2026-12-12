#include "session_probe.h"
#include <stdio.h>
int main(void) {
    for (int i = 0; i < 100; ++i) {
        if (!smw_host_session_diagnostic()) {
            fputs("session diagnostic failed\n", stderr);
            return 1;
        }
    }
    puts("session diagnostic passed 100 times");
    return 0;
}
