// Build-time only. Use the macOS signing service with an in-memory identity.
// No changes to login keychains, system trust settings or privacy permissions.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

// Apple Security.framework build-time SPI (SecCodeSignerRemote.h, macOS 13.3+).
// "Remote" means the caller provides the signing callback. It runs locally here.
typedef CFDataRef (^SignDigest)(CFDataRef, uint32_t, SecKeyAlgorithm);
extern OSStatus SecCodeSignerRemoteCreate(CFDictionaryRef, CFArrayRef, SecCSFlags, CFTypeRef *, CFErrorRef *);
extern OSStatus SecCodeSignerRemoteAddSignature(CFTypeRef, SecStaticCodeRef, SecCSFlags, SignDigest, CFErrorRef *);

static void check(OSStatus status, NSString *step) {
    if (status == errSecSuccess) return;
    NSLog(@"%@: %@ (%d)", step, CFBridgingRelease(SecCopyErrorMessageString(status, NULL)), (int)status);
    exit(1);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *folder = @(argv[1]);
        NSData *data = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"key.der"]];
        NSData *certificate = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"certificate.der"]];
        if (!data || !certificate) return 1;
        NSDictionary *attributes = @{(__bridge NSString *)kSecAttrKeyType: (__bridge NSString *)kSecAttrKeyTypeRSA,
                                     (__bridge NSString *)kSecAttrKeyClass: (__bridge NSString *)kSecAttrKeyClassPrivate};
        SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)data, (__bridge CFDictionaryRef)attributes, NULL);
        SecCertificateRef cert = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)certificate);
        if (!key || !cert) return 1;
        NSData *issuerData = [NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"issuer.der"]];
        if (!issuerData) return 1;
        SecCertificateRef issuer = SecCertificateCreateWithData(NULL, (__bridge CFDataRef)issuerData);
        if (!issuer) return 1;
        CFTypeRef signer = NULL;
        NSArray *chain = @[(__bridge id)cert, (__bridge id)issuer];
        check(SecCodeSignerRemoteCreate((__bridge CFDictionaryRef)@{}, (__bridge CFArrayRef)chain,
                                        kSecCSDefaultFlags, &signer, NULL), @"Create local signer");
        SecStaticCodeRef target = NULL;
        NSURL *url = [NSURL fileURLWithPath:@(argv[2])];
        check(SecStaticCodeCreateWithPath((__bridge CFURLRef)url, kSecCSDefaultFlags, &target), @"Open app");
        CFErrorRef detail = NULL;
        SignDigest sign = ^CFDataRef(CFDataRef digest, uint32_t algorithm, SecKeyAlgorithm signature) {
            return SecKeyCreateSignature(key, signature, digest, NULL);
        };
        OSStatus status = SecCodeSignerRemoteAddSignature(signer, target, kSecCSDefaultFlags, sign, &detail);
        if (detail) NSLog(@"%@", CFBridgingRelease(detail));
        check(status, @"Sign app");
        CFRelease(target);
        CFRelease(signer);
        CFRelease(issuer);
        CFRelease(cert);
        CFRelease(key);
    }
    return 0;
}
