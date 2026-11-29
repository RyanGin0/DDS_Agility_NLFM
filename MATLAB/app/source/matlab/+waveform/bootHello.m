function info=bootHello(cfg,operation)
%BOOTHELLO Read-only HELLO, or explicitly invoke an injected boot then poll it.
% Normal connect never invokes bootFcn. HELLO verifies PS identity, not RF/bit.
arguments
    cfg (1,1) struct
    operation {mustBeMember(operation,{'hello','boot'})}='hello'
end
p=cfg.fpga;
if ~isfield(p,'timeout_s'),p.timeout_s=10;end
validateattributes(p.timeout_s,{'numeric'},{'scalar','finite','positive'});
hasExpected=isfield(p,'expected_build_id');
schema3=isfield(cfg,'schema') && cfg.schema==3;
labCompact=isfield(cfg,'lab') && isstruct(cfg.lab) && isfield(cfg.lab,'enabled') && cfg.lab.enabled;
if labCompact && ~schema3,error('Waveform:Firmware','Lab compact requires schema3');end
if ~hasExpected && ~schema3,error('Waveform:Firmware','fpga.expected_build_id required for legacy HELLO.');end
if hasExpected,validateattributes(p.expected_build_id,{'numeric'},{'scalar','integer','>=',0,'<=',4294967295});end
if strcmp(operation,'hello'),info=probe();return;end
if ~isfield(p,'bootFcn') || ~isa(p.bootFcn,'function_handle'),error('Waveform:Boot','Explicit authorized fpga.bootFcn required.');end
p.bootFcn();
if isfield(p,'boot_timeout_s'),limit=p.boot_timeout_s;else,limit=60;end
validateattributes(limit,{'numeric'},{'scalar','finite','positive'});
started=tic;attempts=0;last='No HELLO';
while toc(started)<limit
    attempts=attempts+1;
    try
        info=probe();info.boot_wait_s=toc(started);info.boot_attempts=attempts;return;
    catch e
        if startsWith(e.identifier,'Waveform:Firmware') || startsWith(e.identifier,'Waveform:Hello') || ...
                (startsWith(e.identifier,'Waveform:') && ~contains(e.identifier,'Timeout') && ~contains(e.identifier,'Transport'))
            rethrow(e);
        end
        last=e.message;
    end
    pause(min(0.1,max(0,limit-toc(started))));
end
error('Waveform:BootNotReady','Boot callback completed but verified DPD HELLO did not arrive within %.3g s: %s',limit,last);

    function value=probe()
        header=zeros(32,1,'uint8');header(1:4)=uint8('DPD1');header(5)=1;header(7)=1;header(9)=32;
        header(13:16)=le(1);header(25:28)=le(correction_image.crc32(header));
        begin=tic;
        if isfield(p,'exchangeFcn'),raw=p.exchangeFcn(header);
        else
            attemptCfg=cfg;
            if strcmp(operation,'boot'),attemptCfg.fpga.timeout_s=min(p.timeout_s,max(0.001,limit-toc(started)));end
            raw=waveform.exchange(attemptCfg,header);
        end
        r=waveform.response(raw);
        if r.message_type~=hex2dec('81') || r.status_code~=0 || r.transaction_id~=1 || ~ismember(numel(r.payload),[32 48])
            error('Waveform:Hello','Expected valid HELLO_ACK.');
        end
        values=decode(r.payload);
        if hasExpected && values(8)~=uint32(p.expected_build_id)
            error('Waveform:Firmware',['PS build 不匹配：板卡 0x%08X，当前选择 0x%08X。' ...
                '请核对 firmware_capabilities.json 中的 selected_firmware 并重新打开上位机。'],values(8),uint32(p.expected_build_id));
        end
        if values(1)~=hex2dec('10000') || bitand(values(2),uint32(7))~=7 || ...
                values(3)<524288 || values(4)<65536
            error('Waveform:Firmware','PS build 0x%08X 报告了不兼容的 HELLO 能力。',values(8));
        end
        value=struct('build_id',values(8),'capabilities',values(2),'link_Mbps',values(7), ...
            'gem',values(5),'phy',values(6),'host_elapsed_s',toc(begin), ...
            'bitstream_verified',false,'hardware_or_rf_acceptance',false);
        value.build_id_bound=hasExpected;
        value.schema3_available=false;
        value.lab_compact_available=false;
        value.general_nlfm_available=false;
        if numel(values)==12
            value.abi_id=values(9);value.abi_version=values(10);
            value.max_segments_per_profile=values(11);value.max_segments_total=values(12);
            value.schema3_available=bitand(values(2),uint32(256))~=0 && values(9)==uint32(hex2dec('56313038')) && ...
                values(10)==uint32(hex2dec('00030001')) && values(11)>=512 && values(12)>=4096;
            value.lab_compact_available=bitand(values(2),uint32(768))==uint32(768) && ...
                values(9)==uint32(hex2dec('56313038')) && ismember(values(10),uint32([hex2dec('00030003') hex2dec('00030004')])) && ...
                values(11)>=128 && values(12)>=256;
            value.general_nlfm_available=value.lab_compact_available && ...
                bitand(values(2),uint32(1024))~=0 && values(10)==uint32(hex2dec('00030004')) && ...
                values(11)>=2048 && values(12)>=4096;
        end
        if isfield(cfg,'general_nlfm') && cfg.general_nlfm && ~value.general_nlfm_available
            error('Waveform:Firmware','通用 NLFM 需要支持分段扩容和 RF 切换表的配套固件。');
        end
        if labCompact
            value.schema3_available=value.lab_compact_available;
            if ~value.lab_compact_available
                error('Waveform:Firmware','Lab compact requires capabilities0x300 and ABI00030003 (128/256); no mutation sent.');
            end
            % These limits describe the verified ABI, not a measured RF result.
            value.supported_waveforms={'CW','LFM','NLFM'};
            value.nlfm_shapes={'quadratic'};
            if value.general_nlfm_available,value.nlfm_shapes{end+1}='general';end
            value.waveform_group_switch_available=bitand(values(2),uint32(32))~=0;
            value.switch_policies={};
            value.max_independent_width_us=500;value.max_agile_width_us=0;
            value.max_paired_groups=1;value.mode_change_requires_reload=true;
        elseif schema3 && ~value.schema3_available
            error('Waveform:Firmware','Historical advanced schema3 requires capability0x100 and ABI00030001 (512/4096); no mutation sent.');
        elseif ~schema3 && value.lab_compact_available
            error('Waveform:Firmware','Lab ABI00030003 requires schema3 with lab.enabled=true; legacy schema2 is unsupported.');
        end
    end
end
function bytes=le(v)
bytes=uint8(bitand(bitshift(uint32(v),-[0;8;16;24]),255));
end
function values=decode(payload)
values=zeros(numel(payload)/4,1,'uint32');
for k=1:numel(values)
    bytes=uint32(payload((k-1)*4+(1:4)));
    values(k)=bitor(bitor(bytes(1),bitshift(bytes(2),8)),bitor(bitshift(bytes(3),16),bitshift(bytes(4),24)));
end
end
