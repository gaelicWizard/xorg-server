//
//  example.m
//  Xquartz
//
//  Created by John on 12/10/26.
//


AppSettings *settings = [[AppSettings alloc] initWithKeyPrefix:@"com.myapp."];

// Writes to NSUserDefaults under key "com.myapp.username"
settings.username = @"alex";

// Writes BOOL under "com.myapp.darkModeEnabled" using custom getter `isDarkModeEnabled`
settings.darkModeEnabled = YES;
if (settings.isDarkModeEnabled) {
    NSLog(@"User %@ prefers dark mode", settings.username);
}
