#import <Foundation/Foundation.h>
#if defined(MUSIC_ATTEMPT_STANDALONE)
#define LOC(key) NSLocalizedString(key, nil)
#else
#import <rootless.h>
#import "../Utils/NSBundle+YTMU.h"
#import "ABCSwitch.h"

#define LOC(key) [NSBundle.ytmu_defaultBundle localizedStringForKey:key value:nil table:nil]
#endif
