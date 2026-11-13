classdef OfflineFpgaTransport < handle
% Deterministic frame-level peer for host sequencing tests, NOT a PS/RTL model.
% It has no sockets. Real host requests are CRC-checked and retained verbatim.
properties
    BuildId
    FailNext=''
    Events={}
    Packets={}
    Running=false
    Sealed=false
    Mode=uint32(0)
    Epoch=uint32(1)
    Operation=uint32(0)
    Plan=uint32(0)
    Generation=uint32(0)
    ApplyCount=uint32(0)
    PointCount=uint32(0)
    CodeCount=uint32(0)
end
methods
    function obj=OfflineFpgaTransport(buildId),obj.BuildId=uint32(buildId);end
    function raw=exchange(obj,packet)
        packet=uint8(packet(:));h=double(typecast(packet(9:10),'uint16'));
        n=double(typecast(packet(17:20),'uint32'));head=packet(1:h);
        crc=typecast(head(25:28),'uint32');head(25:28)=0;
        assert(numel(packet)==h+n && correction_image.crc32(head)==crc, 'Test:Frame','Invalid host header');
        assert(correction_image.crc32(packet(h+1:end))==typecast(packet(21:24),'uint32'), 'Test:Frame','Invalid host payload');
        tx=typecast(packet(13:16),'uint32');message=double(packet(7));
        switch message
            case 1
                event='hello';reply=hex2dec('81');
                words=uint32([hex2dec('10000') hex2dec('31F') 524288 65536 0 0 1000 obj.BuildId hex2dec('56313038') hex2dec('30003') 128 256]);
            case hex2dec('16')
                event='status';reply=hex2dec('97');words=obj.planStatus();
            case hex2dec('11')
                event='nyquist';reply=hex2dec('92');
                assert(~obj.Running,'Test:Sequence','Nyquist sent before STOP');
                obj.Sealed=false;zones=typecast(packet(h+(1:8)),'uint32');words=[zones;uint32(1);uint32(1)];
            case {hex2dec('13'),hex2dec('14'),hex2dec('15'),hex2dec('17')}
                obj.Operation=typecast(packet(49:52),'uint32');
                assert(typecast(packet(53:56),'uint32')==obj.Epoch,'Test:Epoch','Mutation epoch mismatch');
                if message==hex2dec('17')
                    event='stop';reply=hex2dec('96');obj.Running=false;
                elseif message==hex2dec('14')
                    event='start';reply=hex2dec('95');
                    assert(obj.Sealed,'Test:Sequence','START without LOAD');obj.Running=true;obj.ApplyCount=obj.ApplyCount+1;
                else
                    event='load';reply=hex2dec('94');
                    assert(~obj.Running,'Test:Sequence','LOAD while running');
                    assert(typecast(packet(37:40),'uint32')==3,'Test:Schema','Non-schema3 plan');
                    obj.Plan=typecast(packet(41:44),'uint32');obj.Mode=typecast(packet(173:176),'uint32');
                    obj.Generation=obj.Generation+1;obj.Sealed=true;
                    if message==hex2dec('15'),event='apply';reply=hex2dec('95');obj.Running=true;end
                end
                words=uint32([obj.Operation obj.Plan obj.Generation obj.ApplyCount 0 1 obj.Mode 0]);
            case hex2dec('1B')
                assert(h==32 && n==136,'Test:CwFrame','Wrong CWQ2 frame shape');
                body=typecast(packet(33:end),'uint32');
                assert(body(1)==hex2dec('43575132'),'Test:CwFrame','Wrong CWQ2 magic');
                command=double(body(3));reply=hex2dec('9B');
                if command~=9,assert(body(2)==obj.Epoch,'Test:Epoch','CWQ2 epoch mismatch');end
                switch command
                    case 9,event='cw_status';
                    case 1,event='cw_stop';obj.Running=false;
                    case 32
                        event='cw_begin';assert(~obj.Running && obj.Sealed && obj.Mode~=3,'Test:Sequence','Missing neutral LOAD before CW BEGIN');
                        obj.Mode=uint32(3);obj.Sealed=false;obj.CodeCount=body(4);obj.PointCount=body(5);
                    case 33,event='cw_point';assert(obj.Mode==3 && ~obj.Sealed,'Test:Sequence','POINT outside unsealed CW plan');
                    case 34,event='cw_code';assert(obj.Mode==3 && ~obj.Sealed,'Test:Sequence','CODE outside unsealed CW plan');
                    case 35,event='cw_seal';obj.Sealed=true;
                    case 36,event='cw_start';assert(obj.Mode==3 && obj.Sealed,'Test:Sequence','CW START without SEAL');obj.Running=true;
                    otherwise,error('Test:LegacyCommand','Unsupported legacy command %u',command);
                end
                words=obj.hardwareStatus();
            otherwise,error('Test:UnexpectedMessage','Unexpected host message 0x%02X',message);
        end
        obj.Events{end+1}=event;obj.Packets{end+1}=packet;
        % Execution may have happened; an invalid reply must never trigger replay.
        if strcmp(obj.FailNext,event),reply=hex2dec('FE');obj.FailNext='';end
        raw=waveform.frame(reply,tx,typecast(words(:),'uint8'));
    end
    function words=hardwareStatus(obj)
        words=zeros(64,1,'uint32');words(1)=obj.Mode;words(3)=2;words(4)=obj.Generation;
        words(5)=uint32(obj.Running);words(18)=uint32(obj.Sealed);words(19)=uint32(~obj.Running);words(21)=3;
        words(33)=3;words(41)=uint32(hex2dec('43575132'));words(44)=1;words(46)=obj.Epoch;
        words(48)=obj.PointCount;words(49)=obj.CodeCount;words(50)=7;
        words(51)=uint32(obj.Running);words(54)=256;words(55)=256;words(56)=7;
    end
    function words=planStatus(obj)
        words=zeros(64,1,'uint32');words(1)=obj.Epoch;words(2)=obj.Operation;words(3)=obj.Plan;
        words(4:6)=obj.Generation;words(7)=obj.ApplyCount;words(8)=uint32(obj.Running);
        words(10)=uint32(obj.Sealed);words(11)=uint32(~obj.Sealed);words(14)=obj.Mode;
        hardware=obj.hardwareStatus();words(17:64)=hardware(1:48);
    end
end
end
