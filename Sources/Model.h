#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const TBErrorDomain;
NSString *TBText(id _Nullable value);
NSDictionary *TBDict(id _Nullable value);
NSArray *TBArray(id _Nullable value);
NSNumber * _Nullable TBNumber(id _Nullable value);
NSError *TBError(NSString *message);
BOOL TBIsAccountID(id _Nullable value);
NSURL *TBDataDirectory(void);
NSURL *TBScopedDirectory(NSString *component, NSString *accountID);
BOOL TBWriteJSON(id payload, NSURL *url, NSError **error);
NSDictionary *TBReadJSON(NSURL *url);
NSString *TBNormalizedIdentity(NSString *value);

NSArray<NSDictionary *> *TBProviders(void);
NSDictionary *TBProvider(NSString *providerID);
NSString *TBTypeTitle(NSDictionary *account);
NSString *TBDefaultDisplayName(NSDictionary *account);
NSString *TBDisplayName(NSDictionary *account);
NSString *TBPlanName(NSDictionary *account, NSDictionary *snapshot);
BOOL TBUsesAntigravity(NSDictionary *account);
BOOL TBUsesAntigravityCLI(NSDictionary *account);

NSDictionary *TBWindow(NSString *name, double used, NSNumber * _Nullable resetsAt);
NSDictionary *TBAmount(NSString *name, NSString *value, NSString *unit);
NSDictionary *TBSnapshot(NSArray *windows, NSArray *amounts, NSString * _Nullable plan);
NSString *TBFormatAmount(NSDictionary *amount);
NSString *TBWeeklyResetText(NSDictionary *snapshot, NSTimeInterval now);
NSString *TBRenewalText(NSDictionary *account, NSDictionary *snapshot, BOOL countdown);
NSString *TBClockText(NSNumber * _Nullable epoch, NSString *format);

@interface TBStore : NSObject
@property (nonatomic, readonly) BOOL demo;
@property (nonatomic, readonly) NSMutableArray<NSMutableDictionary *> *accounts;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, NSDictionary *> *snapshots;
@property (nonatomic, readonly) NSMutableDictionary<NSString *, NSString *> *errors;
@property (nonatomic, readonly) NSMutableDictionary *preferences;
- (instancetype)initWithDemo:(BOOL)demo;
- (NSMutableDictionary * _Nullable)account:(NSString * _Nullable)accountID;
- (NSDictionary *)snapshot:(NSString *)accountID;
- (NSArray<NSDictionary *> *)visibleAccounts;
- (BOOL)save:(NSError **)error;
- (BOOL)saveSnapshot:(NSDictionary *)snapshot accountID:(NSString *)accountID error:(NSError **)error;
- (BOOL)removeAccount:(NSString *)accountID error:(NSError **)error;
@end

NS_ASSUME_NONNULL_END
