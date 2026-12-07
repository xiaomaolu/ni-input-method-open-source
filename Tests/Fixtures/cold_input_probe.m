BOOL AIIMEVerifyInputSessionBridge(NSString **error) {
 [NSApplication sharedApplication];
 NSString *input = [NSString stringWithContentsOfFile:NSProcessInfo.processInfo.environment[@"NI_CASES"] encoding:NSUTF8StringEncoding error:nil];
 if (!input.length) return NO;
 for(NSString *line in [input componentsSeparatedByString:@"\n"]) { @autoreleasepool {
 NSArray *f=[line componentsSeparatedByString:@"\t"]; if(f.count!=3)continue;
 id<AIIMEInputSessionHandling> s=[[NSClassFromString(@"AIIMEInputSession") alloc] init];
 AIIMEDiagnosticTextClient *c=[[AIIMEDiagnosticTextClient alloc] init];
 NSString *keys=f[1]; NSMutableArray *times=[NSMutableArray array];
 for(NSUInteger i=0;i<keys.length;i++){ double t=NSProcessInfo.processInfo.systemUptime;
 [s aiimeHandleEvent:AIIMEDiagnosticKeyEvent([keys substringWithRange:NSMakeRange(i,1)],0) client:c];
 [times addObject:@((NSProcessInfo.processInfo.systemUptime-t)*1000)];}
 NSMutableArray *words=[NSMutableArray array];for(NSString *p in [s aiimeDiagnosticCandidatePresentation]) [words addObject:[p componentsSeparatedByString:@"\t"].firstObject];
 NSDictionary *row=@{@"group":f[0],@"raw":keys,@"want":f[2],@"page":words,@"ms":times};
 puts([[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:row options:0 error:nil] encoding:NSUTF8StringEncoding] UTF8String]);
 [s aiimeCommandNamed:@"cancelOperation:" client:c]; [s release]; [c release];
 }}
 // A displayed native prefix should leave the rest editable, with no premature commit.
 for (NSArray *input in @[@[@"wozailxdengni", @6], @[@"mingtianxwquyiyuan", @7]]) {
   id<AIIMEInputSessionHandling> session=[[NSClassFromString(@"AIIMEInputSession") alloc] init];
   AIIMEDiagnosticTextClient *client=[[AIIMEDiagnosticTextClient alloc] init];
   NSString *keys=input[0];
   for(NSUInteger i=0;i<keys.length;++i)
     [session aiimeHandleEvent:AIIMEDiagnosticKeyEvent([keys substringWithRange:NSMakeRange(i,1)],0) client:client];
   NSArray *rows=[session aiimeDiagnosticCandidatePresentation];
   BOOL partial=NO;
   for(NSUInteger i=0;i<rows.count;++i) {
     NSString *w=[rows[i] componentsSeparatedByString:@"\t"].firstObject;
     if(w.length<2 || w.length>=[input[1] unsignedIntegerValue] ||
        [w rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(0x3400,0x9fff-0x3400+1)].invertedSet].location!=NSNotFound) continue;
     NSString *digit=[NSString stringWithFormat:@"%lu",(unsigned long)i+1];
     [session aiimeHandleEvent:AIIMEDiagnosticKeyEvent(digit,0) client:client];
     partial=[client.markedText hasPrefix:w] && client.markedText.length>w.length &&
             !client.insertedText.length && [session aiimeDiagnosticCandidatePresentation].count>0;
     fprintf(stderr,"PREFIX %s %s -> %s partial=%d\n",keys.UTF8String,w.UTF8String,client.markedText.UTF8String,partial);
     if (partial) {
       [session aiimeHandleEvent:AIIMEDiagnosticKeyEvent(@" ",0) client:client];
       partial=!client.markedText.length && [client.insertedText hasPrefix:w] && client.insertedText.length>w.length;
       fprintf(stderr,"PREFIX_FINAL %s committed=%d\n",keys.UTF8String,partial);
     }
     break;
   }
   [session aiimeCommandNamed:@"cancelOperation:" client:client];[session release];[client release];
   if (!partial && NSProcessInfo.processInfo.environment[@"NI_REQUIRE_PREFIX"]) return NO;
 }
 // Exercise visible number-key selection and durable reselection, on the
 // disposable diagnostic dictionary only. Run after all cold measurements.
 for (NSArray *pair in @[@[@"shiyanshi", @"实验室"], @[@"mingtianxwquyiyuan", @"明天下午去医院"]]) {
   id<AIIMEInputSessionHandling> session=[[NSClassFromString(@"AIIMEInputSession") alloc] init];
   AIIMEDiagnosticTextClient *client=[[AIIMEDiagnosticTextClient alloc] init];
   NSString *keys=pair[0], *want=pair[1];
   NSMutableArray *positions=[NSMutableArray array];
   for (int round=0; round<3; ++round) {
     for (NSUInteger i=0;i<keys.length;++i)
       [session aiimeHandleEvent:AIIMEDiagnosticKeyEvent([keys substringWithRange:NSMakeRange(i,1)],0) client:client];
     NSArray *rows=[session aiimeDiagnosticCandidatePresentation];
     NSInteger target=-1, alternate=-1;
     for(NSUInteger i=0;i<rows.count;++i){
       NSString *word=[rows[i] componentsSeparatedByString:@"\t"].firstObject;
       if ([word isEqual:want]) target=i;
       else if (alternate<0 && word.length==want.length) alternate=i;
     }
     [positions addObject:@(target+1)];
     NSInteger pick=round==0?alternate:target;
     if (pick<0 || pick>=9) break;
     NSString *number=[NSString stringWithFormat:@"%ld",(long)pick+1];
     if (round<2) [session aiimeHandleEvent:AIIMEDiagnosticKeyEvent(number,0) client:client];
   }
   fprintf(stderr,"RESELECT %s %s\n",keys.UTF8String,positions.description.UTF8String);
   BOOL ok=positions.count==3 && [positions[1] integerValue]>0 && [positions[2] integerValue]==1;
   [session aiimeCommandNamed:@"cancelOperation:" client:client];[session release];[client release];
   if(!ok) return NO;
 }
 return YES;
}
