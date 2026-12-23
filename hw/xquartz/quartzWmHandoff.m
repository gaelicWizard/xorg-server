#ifdef HAVE_DIX_CONFIG_H
#include <dix-config.h>
#endif

#import <Foundation/Foundation.h>

#include "dix.h"
#include "dixstruct.h"
#include "misc.h"
#include "opaque.h"
#include "quartzWmHandoff.h"
#include "resource.h"
#include "scrnintstr.h"
#include "windowstr.h"
#include "X.h"
#include "Xproto.h"

static NSString *const kBackupWmPathDefaultsKey = @"backup_wm_path";

static int (*SavedProcChangeWindowAttributes)(ClientPtr client) = NULL;
static BOOL gWmHandoffInstalled = NO;
static BOOL gBackupWmKickEnabled = NO;
static NSString *gBackupWmResolvedPath = nil;
static NSTask *gBackupWmTask = nil;

static unsigned long gBackupWmGeneration = 0;
static ClientPtr gBackupWmClient = NULL;
static BOOL gBackupWmSlotConsumed = NO;

static BOOL
QuartzWmHandoffResolveEnabled(void)
{
    @autoreleasepool {
        gBackupWmResolvedPath = nil;

        NSString *rawPath = [[NSUserDefaults standardUserDefaults]
            stringForKey:kBackupWmPathDefaultsKey];
        if (rawPath.length == 0)
            return NO;

        NSString *path = [rawPath stringByExpandingTildeInPath];
        if (![[NSFileManager defaultManager] isExecutableFileAtPath:path])
            return NO;

        gBackupWmResolvedPath = [path copy];
        return YES;
    }
}

static void
QuartzWmSyncGeneration(void)
{
    if (gBackupWmGeneration != serverGeneration) {
        if (gBackupWmTask.running)
            [gBackupWmTask terminate];
        gBackupWmTask = nil;

        gBackupWmGeneration = serverGeneration;
        gBackupWmClient = NULL;
        gBackupWmSlotConsumed = NO;
    }
}

static BOOL
QuartzAnyRootHasRedirectHolder(void)
{
    for (int i = 0; i < screenInfo.numScreens; i++) {
        WindowPtr pRoot = screenInfo.screens[i]->root;
        if (pRoot == NULL)
            continue;

        for (OtherClients *others = wOtherClients(pRoot); others; others = others->next) {
            if (others->mask & SubstructureRedirectMask)
                return YES;
        }
    }

    return NO;
}

static BOOL
QuartzExtractEventMask(const xChangeWindowAttributesReq *req,
                       size_t reqBytes,
                       Mask *outMask)
{
    if (!(req->valueMask & CWEventMask))
        return NO;

    const CARD32 *values = (const CARD32 *)(req + 1);
    size_t valueCount = (reqBytes - sizeof(xChangeWindowAttributesReq)) / sizeof(CARD32);
    Mask lowerBits = req->valueMask & (CWEventMask - 1);
    size_t idx = (size_t)__builtin_popcount((unsigned int)lowerBits);

    if (idx >= valueCount)
        return NO;

    *outMask = (Mask)values[idx];
    return YES;
}

static int
QuartzProcChangeWindowAttributes(ClientPtr client)
{
    REQUEST(xChangeWindowAttributesReq);
    REQUEST_AT_LEAST_SIZE(xChangeWindowAttributesReq);

    QuartzWmSyncGeneration();

    Mask newEventMask = 0;
    size_t reqBytes = (size_t)client->req_len << 2;
    WindowPtr pWin = NULL;
    BOOL wantsRootRedirect =
        gBackupWmKickEnabled &&
        QuartzExtractEventMask(stuff, reqBytes, &newEventMask) &&
        (newEventMask & SubstructureRedirectMask) &&
        dixLookupWindow(&pWin, stuff->window, client, DixSetAttrAccess) == Success &&
        pWin->parent == NULL;

    if (wantsRootRedirect && gBackupWmClient != NULL) {
        for (OtherClients *others = wOtherClients(pWin); others; ) {
            OtherClients *next = others->next;
            ClientPtr holder = rClient(others);

            if ((others->mask & SubstructureRedirectMask) &&
                !SameClient(others, client) &&
                holder == gBackupWmClient) {
                gBackupWmClient = NULL;
                gBackupWmSlotConsumed = YES;
                CloseDownClient(holder);
            }
            others = next;
        }
    }

    int rc = SavedProcChangeWindowAttributes(client);

    if (rc == Success && wantsRootRedirect) {
        if (gBackupWmClient == NULL && !gBackupWmSlotConsumed) {
            gBackupWmClient = client;
            gBackupWmSlotConsumed = YES;
        }
    } else if (rc == Success &&
               gBackupWmClient == client &&
               pWin != NULL &&
               pWin->parent == NULL &&
               !(newEventMask & SubstructureRedirectMask)) {
        gBackupWmClient = NULL;
    }

    return rc;
}

static void
QuartzWmHandoffClientStateCallback(CallbackListPtr *pcbl,
                                   void *nulldata,
                                   void *calldata)
{
    NewClientInfoRec *pci = (NewClientInfoRec *)calldata;
    if (pci->client->clientState == ClientStateGone &&
        pci->client == gBackupWmClient) {
        gBackupWmClient = NULL;
    }
}

void
QuartzWmHandoffSetupForGeneration(void)
{
    gBackupWmKickEnabled = QuartzWmHandoffResolveEnabled();
    QuartzWmSyncGeneration();

    if (!gWmHandoffInstalled) {
        SavedProcChangeWindowAttributes = ProcVector[X_ChangeWindowAttributes];
        ProcVector[X_ChangeWindowAttributes] = QuartzProcChangeWindowAttributes;
        AddCallback(&ClientStateCallback, QuartzWmHandoffClientStateCallback, NULL);
        gWmHandoffInstalled = YES;
    }
}

BOOL
QuartzWmHandoffRearmForBackupWm(void)
{
    QuartzWmSyncGeneration();

    if (!gBackupWmKickEnabled || QuartzAnyRootHasRedirectHolder())
        return NO;

    gBackupWmClient = NULL;
    gBackupWmSlotConsumed = NO;
    return YES;
}

BOOL
QuartzWmHandoffLaunchBackupWm(void)
{
    if (!gBackupWmKickEnabled || gBackupWmResolvedPath.length == 0)
        return NO;

    if (gBackupWmTask.running)
        return YES;

    if (!QuartzWmHandoffRearmForBackupWm())
        return NO;

    @autoreleasepool {
        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:gBackupWmResolvedPath];

        NSMutableDictionary<NSString *, NSString *> *env =
            [[[NSProcessInfo processInfo] environment] mutableCopy];
        if (display != NULL && display[0] != '\0')
            env[@"DISPLAY"] = [NSString stringWithFormat:@":%s", display];
        task.environment = env;

        unsigned long launchGen = serverGeneration;
        task.terminationHandler = ^(NSTask *finishedTask) {
            if (gBackupWmTask == finishedTask && gBackupWmGeneration == launchGen)
                gBackupWmTask = nil;
        };

        NSError *error = nil;
        if (![task launchAndReturnError:&error]) {
            gBackupWmSlotConsumed = YES;
            return NO;
        }

        gBackupWmTask = task;
        return YES;
    }
}
