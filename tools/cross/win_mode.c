// FileStat.mode on Windows, from a security descriptor: lib/preamble.h's
// __blitz_win_dacl_mode over descriptors that state each part of its mapping,
// one per line. Built and run by tools/cross_test.sh.
//
//   win_mode --cases    every case below: `ok <mode> <what>` (mode in octal), or
//                       `FAIL <what>: <got>, expected <want>`
//
// A case's descriptor is SDDL with `self` for the user the process runs as and
// `grp` for a group SID of its own, the file's primary group. Wine keeps the
// descriptor a program builds in memory as Windows does — only a file's is
// synthesized from its Unix mode — so these are the descriptors real Windows
// would hand the mapping. The leaf File.createOwnerOnly creates its file with
// is read from its own builder, __blitz_owner_only_sd.
//
// Not Blitz-emitted C: a probe of the platform, compiled with the target's gcc.
#include "preamble.h"

static char self[192];
static const char* grp = "S-1-5-21-1-2-3-513";
static int failed = 0;

static void check(const char* what, PSECURITY_DESCRIPTOR sd, i64 want) {
    PSID owner = NULL, group = NULL;
    PACL dacl = NULL;
    BOOL present = FALSE, defaulted = FALSE;
    GetSecurityDescriptorOwner(sd, &owner, &defaulted);
    GetSecurityDescriptorGroup(sd, &group, &defaulted);
    GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted);
    const i64 got = __blitz_win_dacl_mode(present ? dacl : NULL, owner, group);
    if (got == want) printf("ok %04llo %s\n", (unsigned long long)got, what);
    else { printf("FAIL %s: %04llo, expected %04llo\n", what, (unsigned long long)got, (unsigned long long)want); failed = 1; }
}

// sddl_case <what> <DACL part, with self/grp> <mode>
static void sddl_case(const char* what, const char* dacl, i64 want) {
    char sddl[1024], expanded[768];
    size_t o = 0;
    for (const char* p = dacl; *p != '\0' && o + 200 < sizeof expanded;) {
        if (strncmp(p, "self", 4) == 0) { o += (size_t)snprintf(expanded + o, sizeof expanded - o, "%s", self); p += 4; }
        else if (strncmp(p, "grp", 3) == 0) { o += (size_t)snprintf(expanded + o, sizeof expanded - o, "%s", grp); p += 3; }
        else expanded[o++] = *p++;
    }
    expanded[o] = '\0';
    snprintf(sddl, sizeof sddl, "O:%sG:%s%s", self, grp, expanded);
    PSECURITY_DESCRIPTOR sd = NULL;
    if (!ConvertStringSecurityDescriptorToSecurityDescriptorA(sddl, SDDL_REVISION_1, &sd, NULL)) {
        printf("FAIL %s: SDDL refused (error %lu): %s\n", what, GetLastError(), sddl); failed = 1; return;
    }
    check(what, sd, want);
    LocalFree(sd);
}

int main(int argc, char** argv) {
    if (argc != 2 || strcmp(argv[1], "--cases") != 0) { fprintf(stderr, "usage: win_mode --cases\n"); return 2; }
    HANDLE tok;
    char buf[256];
    DWORD n = 0;
    char* s = NULL;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok) || !GetTokenInformation(tok, TokenUser, buf, sizeof buf, &n)
        || !ConvertSidToStringSidA(((TOKEN_USER*)buf)->User.Sid, &s)) { fprintf(stderr, "win_mode: no user SID\n"); return 1; }
    snprintf(self, sizeof self, "%s", s);
    LocalFree(s);
    CloseHandle(tok);

    PSECURITY_DESCRIPTOR leaf = NULL;
    if (__blitz_owner_only_sd(&leaf) != ERROR_SUCCESS) { printf("FAIL the leaf's descriptor: not built\n"); return 1; }
    check("File.createOwnerOnly's descriptor: its owner reads and writes, nobody else anything", leaf, 0600);
    LocalFree(leaf);

    sddl_case("FILE_ALL_ACCESS to the owner alone", "D:P(A;;FA;;;self)", 0700);
    sddl_case("the owner, and Everyone read+execute", "D:P(A;;FA;;;self)(A;;0x1200a9;;;WD)", 0755);
    sddl_case("the owner read+write, the primary group read", "D:P(A;;FRFW;;;self)(A;;FR;;;grp)", 0640);
    sddl_case("a deny to Everyone before the owner's allow takes write from every class", "D:(D;;FW;;;WD)(A;;FA;;;self)", 0500);
    sddl_case("an allow before a deny keeps what it granted", "D:(A;;FA;;;self)(D;;FA;;;WD)", 0700);
    sddl_case("a deny to the group alone leaves the owner and other", "D:(D;;FW;;;grp)(A;;FRFW;;;WD)", 0646);
    sddl_case("generic rights map through the file mapping", "D:P(A;;GA;;;self)(A;;GR;;;AU)", 0744);
    sddl_case("BUILTIN\\Users is every account", "D:P(A;;GRGX;;;BU)", 0555);
    sddl_case("Authenticated Users is every account", "D:P(A;;FRFW;;;AU)", 0666);
    sddl_case("OWNER RIGHTS is the owner", "D:P(A;;FRFW;;;OW)", 0600);
    sddl_case("an inherit-only entry does not apply to the file", "D:P(A;OICIIO;FA;;;WD)(A;;FR;;;self)", 0400);
    sddl_case("SYSTEM and Administrators have no class", "D:P(A;;FA;;;SY)(A;;FA;;;BA)(A;;FR;;;self)", 0400);
    sddl_case("an empty DACL grants nothing", "D:P", 0);
    // A NULL DACL, built directly: wine's SDDL parser reads NO_ACCESS_CONTROL as
    // an empty DACL, which is the opposite.
    SECURITY_DESCRIPTOR null_sd;
    InitializeSecurityDescriptor(&null_sd, SECURITY_DESCRIPTOR_REVISION);
    SetSecurityDescriptorDacl(&null_sd, TRUE, NULL, FALSE);
    check("a NULL DACL grants everything", &null_sd, 0777);
    fflush(stdout);
    return failed;
}
