// Optional macOS menu bar companion. Only answers an outstanding iDream tap.
// No event monitors, screen capture, clipboard, key events or AX value reads.
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ServiceManagement/ServiceManagement.h>
#include "share.h"

static id attr(AXUIElementRef element, CFStringRef name) {
    CFTypeRef result = NULL;
    if (AXUIElementCopyAttributeValue(element, name, &result) != kAXErrorSuccess) return nil;
    return CFBridgingRelease(result);
}

static BOOL writable(AXUIElementRef field) {
    NSString *role = attr(field, kAXRoleAttribute);
    BOOL input = [role isEqual:@"AXTextField"] || [role isEqual:@"AXTextArea"] ||
                 [role isEqual:@"AXComboBox"] || [role isEqual:@"AXSecureTextField"] ||
                 [role isEqual:@"AXSearchField"];
    if (!input || [attr(field, kAXEnabledAttribute) isEqual:@NO]) return NO;
    id editable = attr(field, CFSTR("AXEditable"));
    if ([editable isEqual:@NO]) return NO;
    // Secure controls can deliberately deny programmatic writes.
    if ([role isEqual:@"AXSecureTextField"] || [attr(field, kAXSubroleAttribute) isEqual:@"AXSecureTextField"]) return YES;
    if ([editable isEqual:@YES]) return YES;
    Boolean settable = false;
    return (AXUIElementIsAttributeSettable(field, kAXValueAttribute, &settable) == kAXErrorSuccess && settable) ||
           (AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute, &settable) == kAXErrorSuccess && settable);
}

static BOOL focusedAtPointer(void) {
    if (!AXIsProcessTrusted()) return NO;
    CGEventRef event = CGEventCreate(NULL);
    if (!event) return NO;
    CGPoint point = CGEventGetLocation(event);
    CFRelease(event);
    AXUIElementRef system = AXUIElementCreateSystemWide();
    AXUIElementSetMessagingTimeout(system, 0.12);
    id focused = attr(system, kAXFocusedUIElementAttribute);
    AXUIElementRef hit = NULL;
    if (focused && CFGetTypeID((__bridge CFTypeRef)focused) == AXUIElementGetTypeID() &&
        writable((__bridge AXUIElementRef)focused)) {
        AXUIElementCopyElementAtPosition(system, point.x, point.y, &hit);
    }
    CFRelease(system);
    // AppKit and WebKit may return a child under the pointer. Reject
    // unrelated hits even if the previous editor has kept its focus.
    id node = CFBridgingRelease(hit);
    for (int i = 0; node && i < 6; i++) {
        if (CFGetTypeID((__bridge CFTypeRef)node) != AXUIElementGetTypeID()) break;
        if (CFEqual((__bridge CFTypeRef)node, (__bridge CFTypeRef)focused)) return YES;
        AXUIElementRef element = (__bridge AXUIElementRef)node;
        NSString *role = attr(element, kAXRoleAttribute);
        if ([role isEqual:@"AXButton"] || [role isEqual:@"AXLink"] || [role isEqual:@"AXScrollBar"]) break;
        node = attr(element, kAXParentAttribute);
    }
    return NO;
}

@interface FocusApp : NSObject <NSApplicationDelegate, NSURLSessionTaskDelegate>
@property(nonatomic, strong) NSStatusItem *item;
@property(nonatomic, strong) NSURLSession *session;
@end

@implementation FocusApp
- (void)request:(NSString *)tag completion:(void (^)(NSInteger, NSData *))done {
    NSURL *url = [NSURL URLWithString:[@"http://" HV_SHARE_ADDR "/.henge/field?" stringByAppendingString:tag]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"PUT";
    req.timeoutInterval = [tag isEqual:@"wait"] ? 32 : 2;
    [[self.session dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *res, NSError *err) {
        done(err ? 0 : [(NSHTTPURLResponse *)res statusCode], data);
    }] resume];
}
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
 willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
- (void)listen {
    if (!AXIsProcessTrusted()) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{ [self listen]; });
        return;
    }
    [self request:@"wait" completion:^(NSInteger code, NSData *data) {
        NSString *tag = data.length == 16 ? [[NSString alloc] initWithData:data encoding:NSASCIIStringEncoding] : nil;
        if (code == 200 && tag && [tag rangeOfCharacterFromSet:
                [NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location == NSNotFound) {
            // Resume the long poll before doing AX work. A newer tap invalidates this one on the host.
            [self listen];
            if (!AXIsProcessTrusted()) return;
            for (int i = 0; i < 3; i++) {
                [NSThread sleepForTimeInterval:i == 0 ? 0.075 : 0.115];
                if (focusedAtPointer()) {
                    [self request:tag completion:^(NSInteger status, NSData *reply) {}];
                    break;
                }
            }
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, code == 204 ? 0 : 5 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{ [self listen]; });
        }
    }];
}
- (void)access:(id)sender {
    if (!AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES}) && sender) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
    }
}
- (void)login:(NSMenuItem *)item {
    NSError *error = nil;
    SMAppService *service = SMAppService.mainAppService;
    if (service.status == SMAppServiceStatusEnabled) [service unregisterAndReturnError:&error];
    else [service registerAndReturnError:&error];
    item.state = service.status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    if (error) [[NSAlert alertWithError:error] runModal];
    else if (service.status == SMAppServiceStatusRequiresApproval) [SMAppService openSystemSettingsLoginItems];
}
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    self.item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.item.button.image = [NSImage imageWithSystemSymbolName:@"keyboard" accessibilityDescription:@"DuoFocus"];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"DuoFocus"];
    [menu addItemWithTitle:@"DuoFocus" action:NULL keyEquivalent:@""];
    [menu addItemWithTitle:@"Autorizar Acessibilidade" action:@selector(access:) keyEquivalent:@""].target = self;
    NSMenuItem *login = [menu addItemWithTitle:@"Abrir ao iniciar sessão" action:@selector(login:) keyEquivalent:@""];
    login.target = self;
    login.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItemWithTitle:@"Sair do DuoFocus" action:@selector(terminate:) keyEquivalent:@"q"].target = NSApp;
    self.item.menu = menu;
    // Register only on explicit installation. Never undo a subsequent
    // preference change when the user reopens the companion.
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--enable-at-login"]) {
        SMAppServiceStatus status = SMAppService.mainAppService.status;
        if (status == SMAppServiceStatusRequiresApproval) [SMAppService openSystemSettingsLoginItems];
        else if (status != SMAppServiceStatusEnabled) [self login:login];
    }
    [self access:nil];
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.connectionProxyDictionary = @{};
    cfg.URLCache = nil;
    cfg.HTTPCookieStorage = nil;
    self.session = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:nil];
    [self listen];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        FocusApp *delegate NS_VALID_UNTIL_END_OF_SCOPE = [FocusApp new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
