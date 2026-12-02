#import <ApplicationServices/ApplicationServices.h>
#import <CoreServices/CoreServices.h>
#import <Foundation/Foundation.h>
#import <Photos/Photos.h>
#include <stdatomic.h>
#include <stdio.h>

@interface BPWaitState : NSObject {
@public
    atomic_bool done;
}
@end

@implementation BPWaitState
- (instancetype)init {
    self = [super init];
    if (self) {
        atomic_init(&done, false);
    }
    return self;
}
@end

static BOOL bp_run_with_runloop(NSTimeInterval timeoutSeconds, void (^workBlock)(dispatch_block_t signalDone)) {
    BPWaitState *state = [[BPWaitState alloc] init];
    CFRunLoopRef mainRL = CFRunLoopGetMain();
    dispatch_block_t signalDone = ^{
        atomic_store(&state->done, true);
        CFRunLoopWakeUp(mainRL);
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @autoreleasepool {
            workBlock(signalDone);
        }
    });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeoutSeconds];
    while (!atomic_load(&state->done)) {
        NSTimeInterval remaining = [deadline timeIntervalSinceNow];
        if (remaining <= 0.0) {
            return NO;
        }
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, remaining < 0.05 ? remaining : 0.05, true);
        }
    }
    return YES;
}

static NSString *bp_auth_status_string(PHAuthorizationStatus status) {
    switch (status) {
        case PHAuthorizationStatusAuthorized:
            return @"authorized";
        case PHAuthorizationStatusLimited:
            return @"limited";
        case PHAuthorizationStatusDenied:
            return @"denied";
        case PHAuthorizationStatusRestricted:
            return @"restricted";
        case PHAuthorizationStatusNotDetermined:
            return @"notDetermined";
        default:
            return @"unknown";
    }
}

static BOOL bp_is_authorized_status(PHAuthorizationStatus status) {
    return status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited;
}

static NSString *bp_json_string(NSDictionary *payload) {
    NSError *jsonErr = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:payload
                                                   options:NSJSONWritingSortedKeys
                                                     error:&jsonErr];
    if (!data) {
        return @"{\"ok\":false,\"code\":\"json_error\",\"error\":\"Failed to serialize JSON output\"}";
    }
    NSString *str = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    return str ?: @"{}";
}

static BOOL bp_emit_json(NSDictionary *payload, NSString *outputPath) {
    NSString *jsonStr = bp_json_string(payload);
    if (outputPath.length > 0) {
        NSString *parent = [outputPath stringByDeletingLastPathComponent];
        if (parent.length > 0) {
            [[NSFileManager defaultManager] createDirectoryAtPath:parent
                                      withIntermediateDirectories:YES
                                                       attributes:nil
                                                            error:nil];
        }
        NSError *writeErr = nil;
        NSString *withNewline = [jsonStr stringByAppendingString:@"\n"];
        if (![withNewline writeToFile:outputPath
                           atomically:YES
                             encoding:NSUTF8StringEncoding
                                error:&writeErr]) {
            fprintf(stderr, "Failed to write output JSON to %s: %s\n",
                    outputPath.UTF8String,
                    writeErr.localizedDescription.UTF8String ?: "unknown error");
            return NO;
        }
    }
    printf("%s\n", jsonStr.UTF8String);
    fflush(stdout);
    return YES;
}

static BOOL bp_determine_automation_permission(NSString *bundleId,
                                               BOOL askUserIfNeeded,
                                               OSStatus *outStatus,
                                               OSErr *outCreateErr) {
    NSData *bundleData = [bundleId dataUsingEncoding:NSUTF8StringEncoding];
    if (!bundleData || bundleData.length == 0) {
        if (outCreateErr) {
            *outCreateErr = paramErr;
        }
        return NO;
    }
    AEAddressDesc targetDesc;
    OSErr createErr = AECreateDesc(typeApplicationBundleID,
                                   bundleData.bytes,
                                   (Size)bundleData.length,
                                   &targetDesc);
    if (createErr != noErr) {
        if (outCreateErr) {
            *outCreateErr = createErr;
        }
        return NO;
    }
    OSStatus status = AEDeterminePermissionToAutomateTarget(&targetDesc,
                                                            typeWildCard,
                                                            typeWildCard,
                                                            (Boolean)(askUserIfNeeded ? 1 : 0));
    AEDisposeDesc(&targetDesc);
    if (outStatus) {
        *outStatus = status;
    }
    if (outCreateErr) {
        *outCreateErr = noErr;
    }
    return YES;
}

static NSString *bp_infer_target_bundle_id(NSString *scriptPath) {
    NSError *readErr = nil;
    NSString *src = [NSString stringWithContentsOfFile:scriptPath encoding:NSUTF8StringEncoding error:&readErr];
    if (!src || src.length == 0) {
        return nil;
    }
    if ([src rangeOfString:@"tell application \"Notes\"" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return @"com.apple.Notes";
    }
    if ([src rangeOfString:@"tell application \"Calendar\"" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return @"com.apple.iCal";
    }
    if ([src rangeOfString:@"tell application \"Messages\"" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return @"com.apple.MobileSMS";
    }
    return nil;
}

static BOOL bp_is_automation_denial_text(NSString *text) {
    if (text.length == 0) {
        return NO;
    }
    NSString *low = [text lowercaseString];
    NSArray<NSString *> *tokens = @[
        @"not authorized",
        @"not permitted",
        @"1743",
        @"1744",
        @"erraeeventnotpermitted",
        @"erraeeventwouldrequireuserconsent",
        @"user canceled",
        @"-128",
        @"authorization",
        @"permission",
        @"denied",
        @"tcc",
        @"not allowed",
    ];
    for (NSString *tok in tokens) {
        if ([low rangeOfString:tok].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static NSString *bp_local_identifier_for_guid(NSString *rawGuid) {
    NSString *trimmed = [rawGuid stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (trimmed.length == 0) {
        return @"";
    }
    if ([trimmed rangeOfString:@"/"].location != NSNotFound) {
        return trimmed;
    }
    return [NSString stringWithFormat:@"%@/L0/001", trimmed];
}

static PHAssetCollection *bp_find_user_album(NSString *albumName) {
    PHFetchResult<PHAssetCollection *> *collections =
        [PHAssetCollection fetchAssetCollectionsWithType:PHAssetCollectionTypeAlbum
                                                 subtype:PHAssetCollectionSubtypeAlbumRegular
                                                 options:nil];
    PHAssetCollection *caseInsensitiveMatch = nil;
    for (PHAssetCollection *collection in collections) {
        NSString *title = collection.localizedTitle;
        if (title.length == 0) {
            continue;
        }
        if ([title isEqualToString:albumName]) {
            return collection;
        }
        if (!caseInsensitiveMatch && [title caseInsensitiveCompare:albumName] == NSOrderedSame) {
            caseInsensitiveMatch = collection;
        }
    }
    return caseInsensitiveMatch;
}

static BOOL bp_resolve_assets(NSArray<NSString *> *rawGuids,
                              NSArray<PHAsset *> * __autoreleasing *outFoundAssets,
                              NSArray<NSString *> * __autoreleasing *outMatchedGuids,
                              NSArray<NSString *> * __autoreleasing *outNotFoundGuids) {
    NSMutableArray<NSString *> *orderedLocalIds = [NSMutableArray array];
    NSMutableSet<NSString *> *seenLocalIds = [NSMutableSet set];
    NSMutableDictionary<NSString *, NSString *> *inputByLocalId = [NSMutableDictionary dictionary];

    for (NSString *raw in rawGuids) {
        NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) {
            continue;
        }
        NSString *localId = bp_local_identifier_for_guid(trimmed);
        if (localId.length == 0 || [seenLocalIds containsObject:localId]) {
            continue;
        }
        [seenLocalIds addObject:localId];
        [orderedLocalIds addObject:localId];
        inputByLocalId[localId] = trimmed;
    }

    if (orderedLocalIds.count == 0) {
        return NO;
    }

    PHFetchResult<PHAsset *> *fetchResult = [PHAsset fetchAssetsWithLocalIdentifiers:orderedLocalIds options:nil];
    NSMutableArray<PHAsset *> *foundAssets = [NSMutableArray arrayWithCapacity:fetchResult.count];
    NSMutableSet<NSString *> *foundLocalIds = [NSMutableSet setWithCapacity:fetchResult.count];
    for (PHAsset *asset in fetchResult) {
        if (asset.localIdentifier.length > 0) {
            [foundAssets addObject:asset];
            [foundLocalIds addObject:asset.localIdentifier];
        }
    }

    NSMutableArray<NSString *> *matchedGuids = [NSMutableArray array];
    NSMutableArray<NSString *> *notFoundGuids = [NSMutableArray array];
    for (NSString *localId in orderedLocalIds) {
        NSString *origGuid = inputByLocalId[localId] ?: localId;
        if ([foundLocalIds containsObject:localId]) {
            [matchedGuids addObject:origGuid];
        } else {
            [notFoundGuids addObject:origGuid];
        }
    }

    if (outFoundAssets) {
        *outFoundAssets = foundAssets;
    }
    if (outMatchedGuids) {
        *outMatchedGuids = matchedGuids;
    }
    if (outNotFoundGuids) {
        *outNotFoundGuids = notFoundGuids;
    }
    return YES;
}

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        BOOL modeStatus = NO;
        BOOL modeAuthorize = NO;
        BOOL modeDelete = NO;
        BOOL modeTrashAlbum = NO;
        BOOL modeAutomationStatus = NO;
        BOOL modeAuthorizeAutomation = NO;
        BOOL modeRunAppleScript = NO;
        NSString *trashAlbumName = nil;
        NSString *automationBundleId = nil;
        NSString *targetBundleId = nil;
        NSString *scriptPath = nil;
        NSString *outputPath = nil;
        NSMutableArray<NSString *> *rawGuids = [NSMutableArray array];
        NSMutableArray<NSString *> *scriptArgs = [NSMutableArray array];
        BOOL afterDoubleDash = NO;

        for (int i = 1; i < argc; i++) {
            NSString *arg = [NSString stringWithUTF8String:argv[i]];
            if (!arg || arg.length == 0) {
                continue;
            }
            if (!afterDoubleDash && [arg isEqualToString:@"--"]) {
                afterDoubleDash = YES;
                continue;
            }
            if (!afterDoubleDash) {
                if ([arg isEqualToString:@"--status"]) {
                    modeStatus = YES;
                    continue;
                } else if ([arg isEqualToString:@"--authorize"]) {
                    modeAuthorize = YES;
                    continue;
                } else if ([arg isEqualToString:@"--delete"]) {
                    modeDelete = YES;
                    continue;
                } else if ([arg isEqualToString:@"--trash-album"]) {
                    if (i + 1 >= argc) {
                        bp_emit_json(@{
                            @"ok": @NO,
                            @"code": @"invalid_args",
                            @"error": @"--trash-album requires an album name"
                        }, outputPath);
                        return 1;
                    }
                    modeTrashAlbum = YES;
                    trashAlbumName = [NSString stringWithUTF8String:argv[++i]];
                    continue;
                } else if ([arg hasPrefix:@"--trash-album="]) {
                    modeTrashAlbum = YES;
                    trashAlbumName = [arg substringFromIndex:[@"--trash-album=" length]];
                    continue;
                } else if ([arg isEqualToString:@"--automation-status"]) {
                    if (i + 1 >= argc) {
                        bp_emit_json(@{
                            @"ok": @NO,
                            @"code": @"invalid_args",
                            @"error": @"--automation-status requires a bundle identifier"
                        }, outputPath);
                        return 1;
                    }
                    modeAutomationStatus = YES;
                    automationBundleId = [NSString stringWithUTF8String:argv[++i]];
                    continue;
                } else if ([arg hasPrefix:@"--automation-status="]) {
                    modeAutomationStatus = YES;
                    automationBundleId = [arg substringFromIndex:[@"--automation-status=" length]];
                    continue;
                } else if ([arg isEqualToString:@"--authorize-automation"]) {
                    if (i + 1 >= argc) {
                        bp_emit_json(@{
                            @"ok": @NO,
                            @"code": @"invalid_args",
                            @"error": @"--authorize-automation requires a bundle identifier"
                        }, outputPath);
                        return 1;
                    }
                    modeAuthorizeAutomation = YES;
                    automationBundleId = [NSString stringWithUTF8String:argv[++i]];
                    continue;
                } else if ([arg hasPrefix:@"--authorize-automation="]) {
                    modeAuthorizeAutomation = YES;
                    automationBundleId = [arg substringFromIndex:[@"--authorize-automation=" length]];
                    continue;
                } else if ([arg isEqualToString:@"--run-applescript"]) {
                    if (i + 1 >= argc) {
                        bp_emit_json(@{
                            @"ok": @NO,
                            @"code": @"invalid_args",
                            @"error": @"--run-applescript requires a script file path"
                        }, outputPath);
                        return 1;
                    }
                    modeRunAppleScript = YES;
                    scriptPath = [NSString stringWithUTF8String:argv[++i]];
                    continue;
                } else if ([arg hasPrefix:@"--run-applescript="]) {
                    modeRunAppleScript = YES;
                    scriptPath = [arg substringFromIndex:[@"--run-applescript=" length]];
                    continue;
                } else if ([arg isEqualToString:@"--target-bundle-id"] || [arg isEqualToString:@"--bundle-id"]) {
                    if (i + 1 >= argc) {
                        bp_emit_json(@{
                            @"ok": @NO,
                            @"code": @"invalid_args",
                            @"error": [NSString stringWithFormat:@"%@ requires a bundle identifier", arg]
                        }, outputPath);
                        return 1;
                    }
                    targetBundleId = [NSString stringWithUTF8String:argv[++i]];
                    continue;
                } else if ([arg hasPrefix:@"--target-bundle-id="]) {
                    targetBundleId = [arg substringFromIndex:[@"--target-bundle-id=" length]];
                    continue;
                } else if ([arg hasPrefix:@"--bundle-id="]) {
                    targetBundleId = [arg substringFromIndex:[@"--bundle-id=" length]];
                    continue;
                } else if ([arg isEqualToString:@"--output"]) {
                    if (i + 1 >= argc) {
                        bp_emit_json(@{
                            @"ok": @NO,
                            @"code": @"invalid_args",
                            @"error": @"--output requires a file path"
                        }, outputPath);
                        return 1;
                    }
                    outputPath = [NSString stringWithUTF8String:argv[++i]];
                    continue;
                } else if ([arg hasPrefix:@"--output="]) {
                    outputPath = [arg substringFromIndex:[@"--output=" length]];
                    continue;
                } else if ([arg hasPrefix:@"-psn_"]) {
                    // Ignore LaunchServices process serial number if present
                    continue;
                } else if ([arg hasPrefix:@"--"]) {
                    bp_emit_json(@{
                        @"ok": @NO,
                        @"code": @"invalid_args",
                        @"error": [NSString stringWithFormat:@"Unknown option: %@", arg]
                    }, outputPath);
                    return 1;
                }
            }

            if (modeDelete || modeTrashAlbum) {
                [rawGuids addObject:arg];
            } else if (modeRunAppleScript) {
                [scriptArgs addObject:arg];
            } else {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"invalid_args",
                    @"error": [NSString stringWithFormat:@"Unexpected argument: %@", arg]
                }, outputPath);
                return 1;
            }
        }

        int modeCount = (modeStatus ? 1 : 0) +
                        (modeAuthorize ? 1 : 0) +
                        (modeDelete ? 1 : 0) +
                        (modeTrashAlbum ? 1 : 0) +
                        (modeAutomationStatus ? 1 : 0) +
                        (modeAuthorizeAutomation ? 1 : 0) +
                        (modeRunAppleScript ? 1 : 0);
        if (modeCount == 0) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"usage",
                @"error": @"Usage: BluePillPhotoHelper [--status | --authorize | --delete [--] <ZUUID...> | --trash-album <AlbumName> [--] <ZUUID...> | --automation-status <bundleId> | --authorize-automation <bundleId> | --run-applescript <script_file> [--target-bundle-id <bundleId>] [-- <arg...>]] [--output <json_path>]"
            }, outputPath);
            return 1;
        }
        if (modeCount > 1) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"invalid_args",
                @"error": @"Specify only one mode flag"
            }, outputPath);
            return 1;
        }

        if (modeStatus) {
            PHAuthorizationStatus st = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
            bp_emit_json(@{
                @"ok": @YES,
                @"authStatus": bp_auth_status_string(st)
            }, outputPath);
            return 0;
        }

        if (modeAuthorize) {
            __block PHAuthorizationStatus resultingStatus = PHAuthorizationStatusNotDetermined;
            BOOL completed = bp_run_with_runloop(120.0, ^(dispatch_block_t signalDone) {
                [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite
                                                           handler:^(PHAuthorizationStatus status) {
                    resultingStatus = status;
                    signalDone();
                }];
            });
            if (!completed) {
                PHAuthorizationStatus current = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"timeout",
                    @"authStatus": bp_auth_status_string(current),
                    @"error": @"Timed out waiting for Photos authorization prompt"
                }, outputPath);
                return 1;
            }
            bp_emit_json(@{
                @"ok": @YES,
                @"authStatus": bp_auth_status_string(resultingStatus)
            }, outputPath);
            return bp_is_authorized_status(resultingStatus) ? 0 : 2;
        }

        if (modeAutomationStatus || modeAuthorizeAutomation) {
            NSString *trimmedBundleId = [automationBundleId stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
            if (trimmedBundleId.length == 0) {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"invalid_args",
                    @"error": @"Bundle identifier must not be empty"
                }, outputPath);
                return 1;
            }
            __block BOOL aeOk = NO;
            __block OSStatus aeStatus = noErr;
            __block OSErr createErr = noErr;
            NSTimeInterval waitLimit = modeAuthorizeAutomation ? 120.0 : 15.0;
            BOOL completed = bp_run_with_runloop(waitLimit, ^(dispatch_block_t signalDone) {
                OSStatus localStatus = noErr;
                OSErr localCreateErr = noErr;
                BOOL localOk = bp_determine_automation_permission(
                    trimmedBundleId, modeAuthorizeAutomation, &localStatus, &localCreateErr);
                aeOk = localOk;
                aeStatus = localStatus;
                createErr = localCreateErr;
                signalDone();
            });
            if (!completed) {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"timeout",
                    @"bundleId": trimmedBundleId,
                    @"authorized": @NO,
                    @"error": @"Timed out waiting for Automation permission check/prompt"
                }, outputPath);
                return 1;
            }
            if (!aeOk) {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"ae_create_failed",
                    @"bundleId": trimmedBundleId,
                    @"status": @((int)createErr),
                    @"authorized": @NO,
                    @"error": [NSString stringWithFormat:@"AECreateDesc failed with OSErr %d", (int)createErr]
                }, outputPath);
                return 1;
            }
            BOOL authorized = (aeStatus == noErr);
            bp_emit_json(@{
                @"ok": @YES,
                @"bundleId": trimmedBundleId,
                @"status": @((int)aeStatus),
                @"authorized": @(authorized)
            }, outputPath);
            if (modeAuthorizeAutomation && (aeStatus == errAEEventNotPermitted || aeStatus == errAEEventWouldRequireUserConsent)) {
                return 2;
            }
            return 0;
        }

        if (modeRunAppleScript) {
            NSString *trimmedScriptPath = [scriptPath stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
            if (trimmedScriptPath.length == 0 || ![[NSFileManager defaultManager] isReadableFileAtPath:trimmedScriptPath]) {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"invalid_args",
                    @"error": [NSString stringWithFormat:@"AppleScript file not found or unreadable: %@", trimmedScriptPath]
                }, outputPath);
                return 1;
            }
            NSString *preflightBundleId = [targetBundleId stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (preflightBundleId.length == 0) {
                preflightBundleId = bp_infer_target_bundle_id(trimmedScriptPath);
            }
            if (preflightBundleId.length > 0) {
                __block BOOL aeOk = NO;
                __block OSStatus aeStatus = noErr;
                __block OSErr createErr = noErr;
                BOOL preflightDone = bp_run_with_runloop(10.0, ^(dispatch_block_t signalDone) {
                    OSStatus localStatus = noErr;
                    OSErr localCreateErr = noErr;
                    BOOL localOk = bp_determine_automation_permission(
                        preflightBundleId, NO, &localStatus, &localCreateErr);
                    aeOk = localOk;
                    aeStatus = localStatus;
                    createErr = localCreateErr;
                    signalDone();
                });
                if (!preflightDone) {
                    bp_emit_json(@{
                        @"ok": @NO,
                        @"code": @"timeout",
                        @"bundleId": preflightBundleId,
                        @"error": @"Timed out during Automation TCC preflight"
                    }, outputPath);
                    return 1;
                }
                if (aeOk && (aeStatus == errAEEventNotPermitted || aeStatus == errAEEventWouldRequireUserConsent)) {
                    bp_emit_json(@{
                        @"ok": @NO,
                        @"code": @"unauthorized",
                        @"bundleId": preflightBundleId,
                        @"status": @((int)aeStatus),
                        @"error": [NSString stringWithFormat:
                            @"macOS Automation permission %@ (%d) for BluePillPhotoHelper -> %@. "
                            @"Grant access in System Settings > Privacy & Security > Automation.",
                            (aeStatus == errAEEventNotPermitted ? @"denied" : @"not yet granted"),
                            (int)aeStatus,
                            preflightBundleId]
                    }, outputPath);
                    return 2;
                }
            }

            NSTask *task = [[NSTask alloc] init];
            task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/osascript"];
            NSMutableArray<NSString *> *taskArgs = [NSMutableArray arrayWithObject:trimmedScriptPath];
            [taskArgs addObjectsFromArray:scriptArgs];
            task.arguments = taskArgs;

            NSPipe *stdoutPipe = [NSPipe pipe];
            NSPipe *stderrPipe = [NSPipe pipe];
            task.standardOutput = stdoutPipe;
            task.standardError = stderrPipe;

            __block NSError *launchErr = nil;
            __block NSData *stdoutData = nil;
            __block NSData *stderrData = nil;
            __block int exitCode = -1;

            BOOL completed = bp_run_with_runloop(25.0, ^(dispatch_block_t signalDone) {
                NSError *localErr = nil;
                if (![task launchAndReturnError:&localErr]) {
                    launchErr = localErr;
                    signalDone();
                    return;
                }
                dispatch_group_t ioGroup = dispatch_group_create();
                __block NSData *tmpOut = nil;
                __block NSData *tmpErr = nil;
                dispatch_group_async(ioGroup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    tmpOut = [stdoutPipe.fileHandleForReading readDataToEndOfFile];
                });
                dispatch_group_async(ioGroup, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    tmpErr = [stderrPipe.fileHandleForReading readDataToEndOfFile];
                });
                [task waitUntilExit];
                if (dispatch_group_wait(ioGroup, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC))) == 0) {
                    stdoutData = tmpOut;
                    stderrData = tmpErr;
                }
                exitCode = task.terminationStatus;
                signalDone();
            });

            if (!completed) {
                if ([task isRunning]) {
                    [task terminate];
                }
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"timeout",
                    @"error": @"Timed out waiting for AppleScript execution via osascript"
                }, outputPath);
                return 1;
            }
            if (launchErr) {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"launch_failed",
                    @"error": launchErr.localizedDescription ?: @"Failed to launch /usr/bin/osascript"
                }, outputPath);
                return 1;
            }

            NSString *stdoutStr = stdoutData
                ? ([[NSString alloc] initWithData:stdoutData encoding:NSUTF8StringEncoding] ?: @"")
                : @"";
            NSString *stderrStr = stderrData
                ? ([[NSString alloc] initWithData:stderrData encoding:NSUTF8StringEncoding] ?: @"")
                : @"";
            NSString *trimmedOut = [stdoutStr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
            NSString *trimmedErr = [stderrStr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";

            if (exitCode == 0) {
                BOOL emitted = bp_emit_json(@{
                    @"ok": @YES,
                    @"returncode": @(0),
                    @"stdout": trimmedOut,
                    @"stderr": trimmedErr
                }, outputPath);
                return emitted ? 0 : 1;
            }

            NSString *detail = trimmedErr.length > 0 ? trimmedErr : (trimmedOut.length > 0 ? trimmedOut : [NSString stringWithFormat:@"osascript exited %d", exitCode]);
            BOOL denied = bp_is_automation_denial_text(detail);
            bp_emit_json(@{
                @"ok": @NO,
                @"code": denied ? @"unauthorized" : @"applescript_failed",
                @"returncode": @(exitCode),
                @"stdout": trimmedOut,
                @"stderr": trimmedErr,
                @"error": detail
            }, outputPath);
            return denied ? 2 : 1;
        }

        // --delete or --trash-album mode
        NSString *trimmedAlbum = [trashAlbumName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        if (modeTrashAlbum && trimmedAlbum.length == 0) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"invalid_args",
                @"error": @"--trash-album requires a non-empty album name"
            }, outputPath);
            return 1;
        }
        if (rawGuids.count == 0) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"invalid_args",
                @"error": modeTrashAlbum
                    ? @"--trash-album requires at least one photo GUID/ZUUID"
                    : @"--delete requires at least one photo GUID/ZUUID"
            }, outputPath);
            return 1;
        }

        PHAuthorizationStatus authStatus = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
        if (!bp_is_authorized_status(authStatus)) {
            NSString *statusStr = bp_auth_status_string(authStatus);
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"unauthorized",
                @"authStatus": statusStr,
                @"error": [NSString stringWithFormat:@"Photos access not granted (%@). Grant Photos permission to BluePillPhotoHelper in System Settings > Privacy & Security > Photos or run BluePillPhotoHelper --authorize.", statusStr]
            }, outputPath);
            return 2;
        }

        NSArray<PHAsset *> *foundAssets = nil;
        NSArray<NSString *> *matchedGuids = nil;
        NSArray<NSString *> *notFoundGuids = nil;
        if (!bp_resolve_assets(rawGuids, &foundAssets, &matchedGuids, &notFoundGuids)) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"invalid_args",
                @"error": @"No valid photo GUIDs provided"
            }, outputPath);
            return 1;
        }

        if (foundAssets.count == 0) {
            NSDictionary *emptyPayload = modeTrashAlbum
                ? @{
                    @"ok": @YES,
                    @"mode": @"trash_album",
                    @"album": trimmedAlbum,
                    @"trashed": @[],
                    @"deleted": @[],
                    @"deletedGuids": @[],
                    @"notFound": notFoundGuids,
                    @"notFoundGuids": notFoundGuids
                }
                : @{
                    @"ok": @YES,
                    @"deletedGuids": @[],
                    @"notFoundGuids": notFoundGuids
                };
            BOOL emitted = bp_emit_json(emptyPayload, outputPath);
            return emitted ? 0 : 1;
        }

        __block NSError *changeErr = nil;
        __block BOOL ok = NO;
        BOOL completed = bp_run_with_runloop(60.0, ^(dispatch_block_t signalDone) {
            NSError *localErr = nil;
            BOOL localOk = NO;
            if (modeTrashAlbum) {
                PHAssetCollection *existingAlbum = bp_find_user_album(trimmedAlbum);
                localOk = [[PHPhotoLibrary sharedPhotoLibrary] performChangesAndWait:^{
                    if (existingAlbum) {
                        PHAssetCollectionChangeRequest *albumReq =
                            [PHAssetCollectionChangeRequest changeRequestForAssetCollection:existingAlbum];
                        [albumReq addAssets:foundAssets];
                    } else {
                        PHAssetCollectionChangeRequest *createReq =
                            [PHAssetCollectionChangeRequest creationRequestForAssetCollectionWithTitle:trimmedAlbum];
                        [createReq addAssets:foundAssets];
                    }
                } error:&localErr];
            } else {
                localOk = [[PHPhotoLibrary sharedPhotoLibrary] performChangesAndWait:^{
                    [PHAssetChangeRequest deleteAssets:foundAssets];
                } error:&localErr];
            }
            changeErr = localErr;
            ok = localOk;
            signalDone();
        });

        if (!completed) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"timeout",
                @"error": @"Timed out waiting for PhotoKit operation"
            }, outputPath);
            return 1;
        }

        if (!ok) {
            NSString *errDesc = changeErr.localizedDescription ?: @"PhotoKit performChangesAndWait failed or was cancelled";
            NSMutableDictionary *errPayload = [NSMutableDictionary dictionaryWithDictionary:@{
                @"ok": @NO,
                @"code": modeTrashAlbum ? @"trash_album_failed" : @"delete_failed",
                @"error": errDesc
            }];
            if (modeTrashAlbum) {
                errPayload[@"mode"] = @"trash_album";
                errPayload[@"album"] = trimmedAlbum;
            }
            if (changeErr) {
                errPayload[@"errorDomain"] = changeErr.domain ?: @"";
                errPayload[@"errorCode"] = @(changeErr.code);
            }
            bp_emit_json(errPayload, outputPath);
            return 1;
        }

        NSDictionary *okPayload = modeTrashAlbum
            ? @{
                @"ok": @YES,
                @"mode": @"trash_album",
                @"album": trimmedAlbum,
                @"trashed": matchedGuids,
                @"deleted": matchedGuids,
                @"deletedGuids": matchedGuids,
                @"notFound": notFoundGuids,
                @"notFoundGuids": notFoundGuids
            }
            : @{
                @"ok": @YES,
                @"deletedGuids": matchedGuids,
                @"notFoundGuids": notFoundGuids
            };
        BOOL emitted = bp_emit_json(okPayload, outputPath);
        return emitted ? 0 : 1;
    }
}
