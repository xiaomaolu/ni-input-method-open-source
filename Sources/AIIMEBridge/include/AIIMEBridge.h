#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AIIMERimeResult : NSObject

@property(nonatomic, readonly) BOOL handled;
@property(nonatomic, copy, readonly) NSString *preedit;
@property(nonatomic, copy, readonly) NSArray<NSString *> *candidates;
@property(nonatomic, copy, readonly, nullable) NSString *commitText;
@property(nonatomic, readonly) NSInteger highlightedCandidateIndex;

@end

@interface AIIMERimeSession : NSObject

- (instancetype)initWithSharedDataPath:(NSString *)sharedDataPath
                          userDataPath:(NSString *)userDataPath;
- (instancetype)initWithSharedDataPath:(NSString *)sharedDataPath
                          userDataPath:(NSString *)userDataPath
                      schemaIdentifier:(NSString *)schemaIdentifier;

@property(nonatomic, readonly) BOOL ready;
@property(nonatomic, copy, readonly) NSString *errorMessage;
@property(nonatomic, copy, readonly) NSString *version;
@property(nonatomic, copy, readonly) NSString *rawInput;

- (BOOL)selectSchemaIdentifier:(NSString *)schemaIdentifier;
- (AIIMERimeResult *)processKey:(NSInteger)keyCode
                       modifiers:(NSUInteger)modifiers;
- (void)setCandidatePageSize:(NSInteger)pageSize;
- (AIIMERimeResult *)changeCandidatePageBackward:(BOOL)backward;
- (AIIMERimeResult *)moveCandidateHighlight:(NSInteger)delta;
- (AIIMERimeResult *)selectVisibleCandidateAtIndex:(NSInteger)index;
- (AIIMERimeResult *)selectHighlightedCandidate;
- (void)clear;

@end

NS_ASSUME_NONNULL_END
