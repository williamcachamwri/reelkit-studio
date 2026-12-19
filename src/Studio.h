#pragma once
#import <UIKit/UIKit.h>
#import "Core.h"
extern NSString *const RSChanged;
BOOL RSOn(NSString *key);
double RSNumber(NSString *key);
void RSNotice(NSString *message);
void RSInstallPlayback(void);
void RSPlayerShown(UIViewController *vc);
void RSPlayerHidden(UIViewController *vc);
void RSPlayback(UIViewController *vc,id p,NSString *videoID,BOOL started);
void RSSleepReset(void);
void RSGraceAfterPiP(void);
void RSOpenLast(void);
void RSOpenReel(NSString *videoID, double seconds);
UIViewController *RSHistoryController(void);
BOOL RKFallbackPiPIsActive(void);
BOOL RKCurrentReelInfo(NSString **clipOut, NSArray<NSURL *> **urlsOut, double *posOut, id *playbackOut, UIWindow **windowOut);
void RKMarkHistoryLaunch(NSString *videoID);
void RKMiniWillDisappear(UIViewController *vc);
BOOL RKIsHistoryMiniPinnedFor(UIViewController *vc);
void RSInstallFeed(void);
BOOL RSFilterModel(id model);
UIViewController *RSTabsController(void);
void RSInstallAppearance(void);
void RSAppear(UIViewController *vc);
void RSDisappear(UIViewController *vc);
void RSInstallDownloads(void);
void RSDownloadCurrent(UIViewController *vc);
void RSRememberMedia(UIViewController *vc,id playback);
void RSInitialize(void);
void RSPresent(UIViewController *vc);
void RSSet(NSString *key, NSNumber *value);
void RSInstallLinks(void);
void RSInstallSettings(void);
void RSVideoAppearance(id playback);
