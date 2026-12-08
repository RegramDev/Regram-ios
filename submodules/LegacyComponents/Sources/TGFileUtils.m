#import <LegacyComponents/TGFileUtils.h>

// MARK: Regram — `UTType` is iOS 14; these are the MobileCoreServices equivalents that still exist
// on iOS 13 (deprecated since 14, which is a warning, not an error).
#import <MobileCoreServices/MobileCoreServices.h>

NSString *TGMimeTypeForFileExtension(NSString *fileExtension)
{
    if (fileExtension == nil)
        return TGMimeTypeForFileUTI(nil);
    CFStringRef fileUTI = UTTypeCreatePreferredIdentifierForTag(kUTTagClassFilenameExtension, (__bridge CFStringRef)fileExtension, NULL);
    NSString *identifier = fileUTI != NULL ? (__bridge_transfer NSString *)fileUTI : nil;
    return TGMimeTypeForFileUTI(identifier);
}

NSString *TGMimeTypeForFileUTI(NSString *fileUTI)
{
    NSString *mimeType = nil;
    if (fileUTI != nil) {
        CFStringRef tag = UTTypeCopyPreferredTagWithClass((__bridge CFStringRef)fileUTI, kUTTagClassMIMEType);
        mimeType = tag != NULL ? (__bridge_transfer NSString *)tag : nil;
    }
    if (mimeType == nil)
        mimeType = @"application/octet-stream";
    return mimeType;
}

NSString *TGTemporaryFileName(NSString *fileExtension)
{
    if (fileExtension == nil)
        fileExtension = @"bin";
    
    int64_t randomId = 0;
    arc4random_buf(&randomId, sizeof(randomId));
    
    return [NSTemporaryDirectory() stringByAppendingPathComponent:[[NSString alloc] initWithFormat:@"%" PRIx64 ".%@", randomId, fileExtension]];
}
