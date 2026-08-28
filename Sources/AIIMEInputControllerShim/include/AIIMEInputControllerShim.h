#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Returns the concrete Objective-C InputMethodKit controller class.
/// Calling this before IMKServer is created also forces the static target to
/// stay linked when the class itself is otherwise discovered from Info.plist.
FOUNDATION_EXPORT Class AIIMEInputControllerClass(void);

/// Exercises the Objective-C-to-Swift callback bridge with a local
/// IMKTextInput test client. This never registers or installs an input source.
FOUNDATION_EXPORT BOOL AIIMEVerifyInputSessionBridge(
    NSString *_Nullable *_Nullable errorMessage
);

NS_ASSUME_NONNULL_END
