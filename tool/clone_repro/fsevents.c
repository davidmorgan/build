// Prints raw FSEvents flags for each event under a directory, using the
// same stream settings as the Dart VM's macOS watcher.
//
// Usage: fsevents DIR SECONDS
#include <CoreServices/CoreServices.h>
#include <stdio.h>
#include <stdlib.h>

static const struct {
  FSEventStreamEventFlags flag;
  const char* name;
} kFlags[] = {
    {kFSEventStreamEventFlagMustScanSubDirs, "MustScanSubDirs"},
    {kFSEventStreamEventFlagHistoryDone, "HistoryDone"},
    {kFSEventStreamEventFlagRootChanged, "RootChanged"},
    {kFSEventStreamEventFlagItemCreated, "Created"},
    {kFSEventStreamEventFlagItemRemoved, "Removed"},
    {kFSEventStreamEventFlagItemInodeMetaMod, "InodeMetaMod"},
    {kFSEventStreamEventFlagItemRenamed, "Renamed"},
    {kFSEventStreamEventFlagItemModified, "Modified"},
    {kFSEventStreamEventFlagItemFinderInfoMod, "FinderInfoMod"},
    {kFSEventStreamEventFlagItemChangeOwner, "ChangeOwner"},
    {kFSEventStreamEventFlagItemXattrMod, "XattrMod"},
    {kFSEventStreamEventFlagItemIsFile, "IsFile"},
    {kFSEventStreamEventFlagItemIsDir, "IsDir"},
    {kFSEventStreamEventFlagItemIsSymlink, "IsSymlink"},
    {kFSEventStreamEventFlagItemIsHardlink, "IsHardlink"},
    {kFSEventStreamEventFlagItemIsLastHardlink, "IsLastHardlink"},
    {kFSEventStreamEventFlagItemCloned, "Cloned"},
};

static void Callback(ConstFSEventStreamRef stream, void* info, size_t count,
                     void* paths, const FSEventStreamEventFlags flags[],
                     const FSEventStreamEventId ids[]) {
  char** path_array = (char**)paths;
  for (size_t i = 0; i < count; i++) {
    printf("FSEVENT id=%llu flags=0x%x", (unsigned long long)ids[i],
           (unsigned)flags[i]);
    for (size_t j = 0; j < sizeof(kFlags) / sizeof(kFlags[0]); j++) {
      if (flags[i] & kFlags[j].flag) printf(" %s", kFlags[j].name);
    }
    printf(" %s\n", path_array[i]);
  }
  fflush(stdout);
}

int main(int argc, char** argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: fsevents DIR SECONDS\n");
    return 2;
  }
  CFStringRef path = CFStringCreateWithCString(NULL, argv[1],
                                               kCFStringEncodingUTF8);
  CFArrayRef array = CFArrayCreate(NULL, (const void**)&path, 1, NULL);
  FSEventStreamRef stream = FSEventStreamCreate(
      NULL, Callback, NULL, array, kFSEventStreamEventIdSinceNow, 0.10,
      kFSEventStreamCreateFlagFileEvents);
  dispatch_queue_t queue = dispatch_queue_create("fsevents", NULL);
  FSEventStreamSetDispatchQueue(stream, queue);
  FSEventStreamStart(stream);
  printf("READY\n");
  fflush(stdout);
  sleep(atoi(argv[2]));
  FSEventStreamStop(stream);
  return 0;
}
