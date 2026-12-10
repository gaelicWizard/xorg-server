//
//  example.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


// 1. Register defaults with full compile-time type checking and autocomplete
[[NSUserDefaults standardUserDefaults] ud_registerDefaultsUsingBlock:^(NSUserDefaults *defaults) {
    defaults.username = @"Guest";
    defaults.windowOpacity = 0.95;
    defaults.darkModeEnabled = YES;
}];

// 2. Observe changes with a self-cleaning block token
self.opacityToken = [[NSUserDefaults standardUserDefaults] ud_observeKey:@"windowOpacity"
                                                                 options:NSKeyValueObservingOptionNew
                                                                 handler:^(id newValue, id oldValue) {
    NSLog(@"Window opacity updated to %@", newValue);
}];

// 3. Reset a property back to its registered default (and notify observers)
[[NSUserDefaults standardUserDefaults] ud_resetValueForKey:@"windowOpacity"];
