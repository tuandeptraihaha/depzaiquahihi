#import "AppDelegate.h"
#import "TVMainViewController.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    TVMainViewController *mainVC = [[TVMainViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:mainVC];
    if (@available(iOS 11.0, *)) {
        nav.navigationBar.prefersLargeTitles = YES;
    }
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
