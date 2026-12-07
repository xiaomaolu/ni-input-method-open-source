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
