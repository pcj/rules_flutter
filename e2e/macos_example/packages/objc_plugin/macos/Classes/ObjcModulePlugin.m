// Regression coverage for `@import FlutterMacOS;` in plugin ObjC sources.
//
// This is the idiom pigeon emits (`messages.g.m`) and that most first-party
// Flutter plugins use. It is materially different from the `#import
// <FlutterMacOS/FlutterMacOS.h>` in the paired header: the `@import` form
// resolves through Clang's module machinery, which needs the framework's own
// `Modules/module.modulemap` to be an *input* to this compile action — the
// framework search path alone is not enough. Keep both forms here so a
// regression in either path is caught.
@import FlutterMacOS;
@import Foundation;

#import "ObjcModulePlugin.h"

@implementation ObjcModulePlugin

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
  FlutterMethodChannel *channel =
      [FlutterMethodChannel methodChannelWithName:@"objc_module_plugin"
                                  binaryMessenger:registrar.messenger];
  ObjcModulePlugin *instance = [[ObjcModulePlugin alloc] init];
  [registrar addMethodCallDelegate:instance channel:channel];
}

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
  result(@"objc_module_plugin");
}

@end
