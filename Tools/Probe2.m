// 诊断用：列出进程，看某个 dylib 被映射进了哪些进程。
// 用法：spprobe2 ShuangpinHints
#include <libproc.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/proc_info.h>

int main(int argc, char **argv) {
    const char *needle = argc > 1 ? argv[1] : "ShuangpinHints";
    int pids[8192];
    int count = proc_listallpids(pids, sizeof(pids));
    if (count <= 0) {
        printf("proc_listallpids failed: %d\n", count);
        return 1;
    }
    for (int i = 0; i < count; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) continue;
        char name[PROC_PIDPATHINFO_MAXSIZE] = {0};
        proc_name(pid, name, sizeof(name));
        uint64_t address = 0;
        BOOL found = NO;
        for (int guard = 0; guard < 20000; guard++) {
            struct proc_regionwithpathinfo info;
            memset(&info, 0, sizeof(info));
            int size = proc_pidinfo(pid, PROC_PIDREGIONPATHINFO, address, &info, sizeof(info));
            if (size <= 0) break;
            if (info.prp_vip.vip_path[0] != 0 && strstr(info.prp_vip.vip_path, needle) != NULL) {
                if (!found) {
                    printf("pid %5d  %-24s  %s\n", pid, name, info.prp_vip.vip_path);
                    found = YES;
                }
            }
            uint64_t next = info.prp_prinfo.pri_address + info.prp_prinfo.pri_size;
            if (next <= address) break;
            address = next;
        }
    }
    return 0;
}
