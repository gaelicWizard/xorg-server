#ifndef QUARTZ_WM_HANDOFF_H
#define QUARTZ_WM_HANDOFF_H

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

void QuartzWmHandoffSetupForGeneration(void);
BOOL QuartzWmHandoffRearmForBackupWm(void);
BOOL QuartzWmHandoffLaunchBackupWm(void);

#ifdef __cplusplus
}
#endif

#endif /* QUARTZ_WM_HANDOFF_H */
