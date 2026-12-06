//
//  GHTTextListEditorViewController.h
//  GHTrans
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface GHTTextListEditorViewController : UIViewController

- (instancetype)initWithTitle:(NSString *)title
                        items:(NSArray<NSString *> *)items
                  placeholder:(NSString *)placeholder;

@property (nonatomic, copy, nullable) void (^onSave)(NSArray<NSString *> *items);

@end

NS_ASSUME_NONNULL_END
