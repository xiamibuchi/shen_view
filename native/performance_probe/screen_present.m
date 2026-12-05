#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <mach/mach_time.h>
#import <signal.h>
#import <objc/runtime.h>
#import <ImageIO/ImageIO.h>
#include "present_marker.h"
extern uint64_t probe_uptime_us(void);

static uint32_t expectedNonce;
static unsigned sampleScale = 2;
static NSString *proofPath;
static unsigned proofPhase;
static void record(NSDictionary *event) {
  NSData *data = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
  fprintf(stdout, "%s\n", [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
  fflush(stdout);
}
@interface Observer : NSObject <SCStreamOutput, SCStreamDelegate>
@end
@implementation Observer
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
  record(@{@"name": @"screen.error", @"error": error.localizedDescription});
  exit(1);
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
  if (type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
  NSArray *attachments = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, NO);
  NSDictionary *info = attachments.firstObject;
  if ([info[SCStreamFrameInfoStatus] integerValue] != SCFrameStatusComplete) return;
  NSNumber *display = info[SCStreamFrameInfoDisplayTime];
  if (!display) return;
  CVPixelBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
  if (!buffer || CVPixelBufferGetPixelFormatType(buffer) != kCVPixelFormatType_32BGRA) return;
  CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  uint8_t *pixels = CVPixelBufferGetBaseAddress(buffer);
  size_t stride = CVPixelBufferGetBytesPerRow(buffer), width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer);
  unsigned phase = 0;
  size_t foundX = 0, foundY = 0;
  // A marker is 16 physical pixels high at scale 2. Sampling every eight
  // rows guarantees an interior row without depending on either window frame.
  for (size_t y = 8; !phase && y + 8 < height; y += 8) {
    const uint8_t *row = pixels + y * stride;
    for (size_t x = 0; !phase && x + 64 * sampleScale < width; x++) {
      uint16_t prefix = 0;
      BOOL valid = YES;
      for (unsigned bit = 0; bit < 16; bit++) {
        const uint8_t *pixel = row + (x + bit * sampleScale + sampleScale / 2) * 4;
        BOOL white = pixel[0] > 224 && pixel[1] > 224 && pixel[2] > 224;
        BOOL black = pixel[0] < 32 && pixel[1] < 32 && pixel[2] < 32;
        if ((!white && !black) || (white != ((0xd35a >> (15 - bit)) & 1))) { valid = NO; break; }
        prefix = (prefix << 1) | white;
      }
      if (!valid || prefix != 0xd35a) continue;
      uint64_t word = 0;
      phase = probe_marker_decode(pixels + (y - 4 * sampleScale) * stride + x * 4, stride, sampleScale, expectedNonce, &word);
      if (phase) { foundX = x; foundY = y; }
    }
  }
  if (phase >= proofPhase && proofPath && foundX >= 16 && foundY >= 16) {
    CGColorSpaceRef color = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, width, height, 8, stride,
      color, kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGImageRef full = CGBitmapContextCreateImage(context);
    CGImageRef crop = CGImageCreateWithImageInRect(full, CGRectMake(foundX - 16, foundY - 16, 2560, 1600));
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:proofPath], CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(destination, crop, NULL);
    BOOL saved = CGImageDestinationFinalize(destination);
    record(@{@"name": @"screen.proof", @"saved": @(saved), @"phase": @(phase), @"path": proofPath});
    CFRelease(destination);
    CGImageRelease(crop);
    CGImageRelease(full);
    CGContextRelease(context);
    CGColorSpaceRelease(color);
    proofPath = nil;
  }
  CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
  if (phase) {
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t timestamp = display.unsignedLongLongValue * timebase.numer / timebase.denom / 1000;
    record(@{@"name": @"probe.present.sample", @"uptimeUs": @(timestamp),
      @"observedUptimeUs": @(probe_uptime_us()), @"acquiredUptimeUs": @(timestamp),
      @"nonce": @(expectedNonce), @"phase": @(phase), @"x": @(foundX), @"y": @(foundY),
      @"captureWidth": @(width), @"captureHeight": @(height)});
  }
}
@end
int main(int argc, char **argv) {
  @autoreleasepool {
    if (argc != 2 && argc != 4) return 64;
    expectedNonce = (uint32_t)strtoul(argv[1], NULL, 16);
    if (argc == 4) { proofPath = @(argv[2]); proofPhase = (unsigned)atoi(argv[3]); }
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES completionHandler:^(SCShareableContent *content, NSError *error) {
      if (error || !content.displays.count) { record(@{@"name": @"screen.error", @"error": error.localizedDescription ?: @"no display"}); exit(1); }
      SCDisplay *display = nil;
      for (SCDisplay *candidate in content.displays) if (candidate.displayID == CGMainDisplayID()) display = candidate;
      if (!display) { record(@{@"name": @"screen.error", @"error": @"main display unavailable"}); exit(1); }
      SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
      SCStreamConfiguration *config = [SCStreamConfiguration new];
      CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display.displayID);
      config.width = CGDisplayModeGetPixelWidth(mode);
      config.height = CGDisplayModeGetPixelHeight(mode);
      CGDisplayModeRelease(mode);
      config.pixelFormat = kCVPixelFormatType_32BGRA;
      config.minimumFrameInterval = CMTimeMake(1, 120);
      config.queueDepth = 8;
      config.showsCursor = NO;
      Observer *observer = [Observer new];
      SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:observer];
      NSError *outputError;
      if (![stream addStreamOutput:observer type:SCStreamOutputTypeScreen sampleHandlerQueue:dispatch_queue_create("shenview.screen", DISPATCH_QUEUE_SERIAL) error:&outputError]) {
        record(@{@"name": @"screen.error", @"error": outputError.localizedDescription}); exit(1);
      }
      [stream startCaptureWithCompletionHandler:^(NSError *startError) {
        if (startError) { record(@{@"name": @"screen.error", @"error": startError.localizedDescription}); exit(1); }
        record(@{@"name": @"screen.ready", @"nonce": @(expectedNonce), @"uptimeUs": @(probe_uptime_us()),
          @"width": @(config.width), @"height": @(config.height), @"minimumFrameInterval": @"1/120", @"queueDepth": @8});
        // Stream and delegate live until the launcher terminates this observer.
        objc_setAssociatedObject(NSApplication.sharedApplication, @selector(main), @[stream, observer], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      }];
    }];
    [[NSRunLoop currentRunLoop] run];
  }
}
