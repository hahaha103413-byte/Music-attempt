#import <UIKit/UIKit.h>

@interface YTMSpineRuntime : NSObject
- (void)runInView:(UIView *)parent source:(NSString *)source action:(NSString *)action
         argument:(id)argument settings:(NSDictionary *)settings
       completion:(void (^)(id value, NSString *error))completion;
- (void)cancel;
@end
