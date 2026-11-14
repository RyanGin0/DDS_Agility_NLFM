function export_cwq2_vectors
% Uses the actual host point compiler and transport framer, without exchanges.
root=fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(root,'MATLAB','app'),fullfile(root,'MATLAB','app','source','matlab'));
folder=fullfile(root,'audit','vectors');if ~isfolder(folder),mkdir(folder);end
q=struct('rf_GHz',[7 8 9 11],'codes',[1 3 2 4], ...
 'amplitude',.5,'phase_deg',[0 90 180 270],'hop_mode','sequence','random_seed',uint32(7));
preview=cw_hop_control('preview',struct('cw_sequence',q));
commands={uint32(9),preview.begin_command};names={'query','begin'};
for k=1:size(preview.point_commands,1)
 commands{end+1}=preview.point_commands(k,:);names{end+1}=sprintf('point_%d',k-1);
end
for k=1:numel(preview.codes)
 commands{end+1}=uint32([34 k-1 preview.codes(k)-1]);names{end+1}=sprintf('code_%d',k-1);
end
commands{end+1}=uint32(35);names{end+1}='seal';
records=struct('file',{},'bytes',{},'sha256',{},'command',{},'epoch',{},'transaction_id',{});
for k=1:numel(commands)
 command=zeros(32,1,'uint32');command(1:numel(commands{k}))=commands{k};
 epoch=uint32(1);if k==1,epoch=uint32(0);end
 payload=typecast([uint32(hex2dec('43575132'));epoch;command],'uint8');
 packet=waveform.frame(hex2dec('1B'),uint32(1000+k),payload,32);
 name=['host_cwq2_' names{k} '.bin'];
 f=fopen(fullfile(folder,name),'wb');assert(f>=0);fwrite(f,packet,'uint8');fclose(f);
 records(k)=struct('file',name,'bytes',numel(packet),'sha256',sha256_hex_compat(packet), ...
  'command',command(1),'epoch',epoch,'transaction_id',1000+k);
end
document=struct('parameters',q,'frames',records,'hardware_accessed',false, ...
 'note','Command frames only. Hardware LOAD also requires STOP, idle verification and neutral schema3 LOAD before BEGIN.');
radarlab.AtomicFile.writeJson(fullfile(folder,'cwq2_manifest.json'),document);
fprintf('Exported %d CWQ2 frames without exchanges.\n',numel(records));
end
