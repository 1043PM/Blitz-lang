// Who may open a file on Windows, read back: the owner and every entry of the
// DACL of a security descriptor. Built and run by tools/cross_test.sh.
//
//   win_dacl <path>     the descriptor of the file at <path>, from
//                       GetSecurityInfo on a handle to it
//   win_dacl --leaf     the descriptor File.createOwnerOnly hands CreateFileA
//                       (__blitz_owner_only_sd, lib/preamble.h, which this
//                       includes so it reads the leaf's own builder)
//
// Prints, one per line:
//   owner <who>                     the owner SID
//   dacl protected|inherits|null    whether the DACL takes entries from the
//                                   directory (null: everyone, everything)
//   ace <type> <mask> <who>[ inherited]   each entry, in order
// where <who> is `self` for the user the process runs as, else the SID.
//
// Not Blitz-emitted C: a probe of the platform, compiled with the target's gcc.
#include "preamble.h"
#include <aclapi.h>

static PSID self_sid(void) {
    HANDLE tok;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok)) return NULL;
    static char buf[256];
    DWORD n = 0;
    PSID sid = NULL;
    if (GetTokenInformation(tok, TokenUser, buf, sizeof buf, &n)) sid = ((TOKEN_USER*)buf)->User.Sid;
    CloseHandle(tok);
    return sid;
}

static void who(PSID sid, PSID self) {
    if (sid == NULL) { printf("none"); return; }
    if (self != NULL && EqualSid(sid, self)) { printf("self"); return; }
    char* s = NULL;
    if (ConvertSidToStringSidA(sid, &s)) { printf("%s", s); LocalFree(s); } else printf("?");
}

static void print_sd(PSECURITY_DESCRIPTOR sd, PSID owner, PACL dacl, BOOL dacl_present) {
    PSID self = self_sid();
    SECURITY_DESCRIPTOR_CONTROL ctl = 0;
    DWORD rev = 0;
    GetSecurityDescriptorControl(sd, &ctl, &rev);
    printf("owner "); who(owner, self); printf("\n");
    if (!dacl_present || dacl == NULL) { printf("dacl null\n"); return; }
    printf("dacl %s\n", (ctl & SE_DACL_PROTECTED) ? "protected" : "inherits");
    for (DWORD i = 0; i < dacl->AceCount; i++) {
        ACE_HEADER* a = NULL;
        if (!GetAce(dacl, i, (void**)&a)) continue;
        const char* type = a->AceType == ACCESS_ALLOWED_ACE_TYPE ? "allow"
                         : a->AceType == ACCESS_DENIED_ACE_TYPE ? "deny" : "other";
        ACCESS_ALLOWED_ACE* x = (ACCESS_ALLOWED_ACE*)a;   // allow and deny share the layout
        printf("ace %s 0x%lx ", type, (unsigned long)x->Mask);
        who((PSID)&x->SidStart, self);
        printf("%s\n", (a->AceFlags & INHERITED_ACE) ? " inherited" : "");
    }
}

int main(int argc, char** argv) {
    if (argc != 2) { fprintf(stderr, "usage: win_dacl <path> | --leaf\n"); return 2; }
    PSECURITY_DESCRIPTOR sd = NULL;
    if (strcmp(argv[1], "--leaf") == 0) {
        const DWORD e = __blitz_owner_only_sd(&sd);
        if (e != ERROR_SUCCESS) { fprintf(stderr, "win_dacl: the leaf's descriptor: error %lu\n", e); return 1; }
        PSID owner = NULL;
        PACL dacl = NULL;
        BOOL present = FALSE, defaulted = FALSE;
        GetSecurityDescriptorOwner(sd, &owner, &defaulted);
        GetSecurityDescriptorDacl(sd, &present, &dacl, &defaulted);
        print_sd(sd, owner, dacl, present);
    } else {
        HANDLE h = CreateFileA(argv[1], READ_CONTROL, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                               NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
        if (h == INVALID_HANDLE_VALUE) { fprintf(stderr, "win_dacl: cannot open %s: error %lu\n", argv[1], GetLastError()); return 1; }
        PSID owner = NULL;
        PACL dacl = NULL;
        const DWORD e = GetSecurityInfo(h, SE_FILE_OBJECT, OWNER_SECURITY_INFORMATION | DACL_SECURITY_INFORMATION,
                                        &owner, NULL, &dacl, NULL, &sd);
        CloseHandle(h);
        if (e != ERROR_SUCCESS) { fprintf(stderr, "win_dacl: GetSecurityInfo: error %lu\n", e); return 1; }
        print_sd(sd, owner, dacl, TRUE);
    }
    LocalFree(sd);
    fflush(stdout);
    return 0;
}
