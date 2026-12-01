#import "Model.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^TBSourceCompletion)(NSDictionary * _Nullable snapshot, NSError * _Nullable error);

BOOL TBSecureSave(NSString *accountID, NSString *secret, NSError **error);
NSString *TBSecureRead(NSString *accountID);
void TBSecureRemove(NSString *accountID);
void TBFetchAccount(NSDictionary *account, TBSourceCompletion completion);
void TBRefreshCursor(NSDictionary *account, TBSourceCompletion completion);
NSTask * _Nullable TBLaunchCodexLogin(NSDictionary *account, void (^finished)(NSError * _Nullable error), NSError **error);
NSDictionary * _Nullable TBParseCodexIdentity(NSDictionary *response, NSError **error);
NSDictionary * _Nullable TBReadCodexIdentity(NSDictionary *account, NSError **error);
void TBDiscardCodexDraft(NSString *accountID);
NSDictionary * _Nullable TBReadCodex(NSDictionary *account, NSError **error);
NSDictionary * _Nullable TBParseDeepSeek(NSDictionary *response, NSError **error);
void TBFetchDeepSeekBalance(NSString *key, TBSourceCompletion completion);
NSDictionary * _Nullable TBParseClaude(NSDictionary *response, NSError **error);
NSDictionary * _Nullable TBParseAntigravityQuota(NSArray<NSString *> *lines, NSString *identity,
                                                NSTimeInterval observedAt, NSError **error);
NSDictionary * _Nullable TBParseAntigravityCLIQuota(NSDictionary *response, NSError **error);
NSDictionary * _Nullable TBParseClaudeIdentity(NSDictionary *response, NSError **error);
NSDictionary * _Nullable TBReadClaudeIdentity(NSDictionary *account, NSError **error);
NSTask * _Nullable TBLaunchClaudeLogin(NSDictionary *account, void (^finished)(NSError * _Nullable error), NSError **error);
void TBDiscardClaudeDraft(NSString *accountID);
NSString * _Nullable TBPrepareClaude(NSDictionary *account, NSError **error);
BOOL TBInstallBrowserHost(NSError **error);
NSURL * _Nullable TBChromeStoreURL(void);
BOOL TBPrepareBrowserLink(NSString *provider, NSString *accountID, NSString *pairCode, NSString *flowID, NSError **error);
NSDictionary *TBReadBrowserLink(NSString *provider, NSString *accountID, NSString *pairCode);
NSString *TBReadBrowserLinkState(NSString *provider, NSString *accountID, NSString *flowID);
void TBClearBrowserLink(NSString *provider, NSString *accountID, BOOL discardReading);
int TBRunBrowserHost(NSString *origin);
int TBRunClaudeStatusLine(NSString *accountID);

NS_ASSUME_NONNULL_END
