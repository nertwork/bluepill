#import <Foundation/Foundation.h>
#import <Photos/Photos.h>
#include <stdio.h>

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

int main(int argc, const char * argv[]) {
    @autoreleasepool {
        BOOL modeStatus = NO;
        BOOL modeAuthorize = NO;
        BOOL modeDelete = NO;
        NSString *outputPath = nil;
        NSMutableArray<NSString *> *rawGuids = [NSMutableArray array];

        for (int i = 1; i < argc; i++) {
            NSString *arg = [NSString stringWithUTF8String:argv[i]];
            if (!arg || arg.length == 0) {
                continue;
            }
            if ([arg isEqualToString:@"--status"]) {
                modeStatus = YES;
            } else if ([arg isEqualToString:@"--authorize"]) {
                modeAuthorize = YES;
            } else if ([arg isEqualToString:@"--delete"]) {
                modeDelete = YES;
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
            } else if ([arg hasPrefix:@"--output="]) {
                outputPath = [arg substringFromIndex:[@"--output=" length]];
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
            } else if (modeDelete) {
                [rawGuids addObject:arg];
            } else {
                bp_emit_json(@{
                    @"ok": @NO,
                    @"code": @"invalid_args",
                    @"error": [NSString stringWithFormat:@"Unexpected argument: %@", arg]
                }, outputPath);
                return 1;
            }
        }

        if (!modeStatus && !modeAuthorize && !modeDelete) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"usage",
                @"error": @"Usage: BluePillPhotoHelper [--status | --authorize | --delete <ZUUID...>] [--output <json_path>]"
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
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            __block PHAuthorizationStatus resultingStatus = PHAuthorizationStatusNotDetermined;
            [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite
                                                       handler:^(PHAuthorizationStatus status) {
                resultingStatus = status;
                dispatch_semaphore_signal(sem);
            }];
            long waited = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_SEC)));
            if (waited != 0) {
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

        // --delete mode
        if (rawGuids.count == 0) {
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"invalid_args",
                @"error": @"--delete requires at least one photo GUID/ZUUID"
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
            bp_emit_json(@{
                @"ok": @NO,
                @"code": @"invalid_args",
                @"error": @"No valid photo GUIDs provided"
            }, outputPath);
            return 1;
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

        NSMutableArray<NSString *> *deletedGuids = [NSMutableArray array];
        NSMutableArray<NSString *> *notFoundGuids = [NSMutableArray array];
        for (NSString *localId in orderedLocalIds) {
            NSString *origGuid = inputByLocalId[localId] ?: localId;
            if ([foundLocalIds containsObject:localId]) {
                [deletedGuids addObject:origGuid];
            } else {
                [notFoundGuids addObject:origGuid];
            }
        }

        if (foundAssets.count == 0) {
            BOOL emitted = bp_emit_json(@{
                @"ok": @YES,
                @"deletedGuids": @[],
                @"notFoundGuids": notFoundGuids
            }, outputPath);
            return emitted ? 0 : 1;
        }

        NSError *delErr = nil;
        BOOL ok = [[PHPhotoLibrary sharedPhotoLibrary] performChangesAndWait:^{
            [PHAssetChangeRequest deleteAssets:foundAssets];
        } error:&delErr];

        if (!ok) {
            NSString *errDesc = delErr.localizedDescription ?: @"PhotoKit performChangesAndWait failed or was cancelled";
            NSMutableDictionary *errPayload = [NSMutableDictionary dictionaryWithDictionary:@{
                @"ok": @NO,
                @"code": @"delete_failed",
                @"error": errDesc
            }];
            if (delErr) {
                errPayload[@"errorDomain"] = delErr.domain ?: @"";
                errPayload[@"errorCode"] = @(delErr.code);
            }
            bp_emit_json(errPayload, outputPath);
            return 1;
        }

        BOOL emitted = bp_emit_json(@{
            @"ok": @YES,
            @"deletedGuids": deletedGuids,
            @"notFoundGuids": notFoundGuids
        }, outputPath);
        return emitted ? 0 : 1;
    }
}
