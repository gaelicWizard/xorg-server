//
//  example.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


// Mark a key (e.g., AppleInterfaceStyle or a custom shared global key) as off-limits in the app domain
[[NSUserDefaults standardUserDefaults] ud_enforceGlobalDomainOnlyForKey:@"AppleInterfaceStyle"];
