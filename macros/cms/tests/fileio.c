#include <stdio.h>
#include <string.h>

#define SPEC "TEST DATA A1 F 80"

static const char *const lines[3] = {
    "first line",
    "second line",
    "third line"
};

int main(void)
{
    char buf[128];
    FILE *f;
    int i;

    f = fopen(SPEC, "w");
    if (f == NULL) {
        printf("fopen w failed\n");
        return 8;
    }
    for (i = 0; i < 3; i++) {
        if (fprintf(f, "%s\n", lines[i]) < 0) {
            printf("write %d failed\n", i);
            return 8;
        }
    }
    if (fclose(f) != 0) {
        printf("fclose w failed\n");
        return 8;
    }

    f = fopen(SPEC, "r");
    if (f == NULL) {
        printf("fopen r failed\n");
        return 8;
    }
    for (i = 0; i < 3; i++) {
        if (fgets(buf, sizeof buf, f) == NULL) {
            printf("read %d failed\n", i);
            return 8;
        }
        buf[strcspn(buf, "\n")] = '\0';
        if (strcmp(buf, lines[i]) != 0) {
            printf("line %d differs: '%s'\n", i, buf);
            return 8;
        }
    }
    if (fgets(buf, sizeof buf, f) != NULL) {
        printf("extra data after line 3\n");
        return 8;
    }
    if (fclose(f) != 0) {
        printf("fclose r failed\n");
        return 8;
    }

    printf("fileio ok: 3 lines written and read back\n");
    return 0;
}
