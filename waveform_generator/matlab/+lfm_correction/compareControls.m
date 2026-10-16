function comparison = compareControls(records, resolution)
%COMPARECONTROLS Compare four fixed-setup groups, each with >=3 independent IDs.
% Repeatability bounds are observed ranges, not confidence intervals.
% RF SFDR comes from a separately documented measurement, never residual FFT.
arguments
    records struct
    resolution (1,1) struct
end
metrics={'frequency_error_rms_hz','seam_frequency_jump_hz','phase_wrapped_rms_rad', ...
    'amplitude_ripple_db','seam_phase_jump_rad','seam_amplitude_jump_db','sfdr_db'};
if ~all(isfield(resolution,metrics)),error('LFMQuality:Comparison','Explicit measurement resolution for every metric required.');end
for name=metrics
    v=resolution.(name{1});
    if ~isnumeric(v) || ~isreal(v) || ~isscalar(v) || ~isfinite(v) || v<0
        error('LFMQuality:Comparison','Resolutions must be finite nonnegative scalars.');
    end
end
required={'condition','setup_sha256','training_capture_ids','analysis','sfdr_db'};
if isempty(records) || ~all(isfield(records,required)),error('LFMQuality:Comparison','Four-condition records required.');end
groups={'off','identity','old','new'};matrix=cell(1,4);ids=cell(1,numel(records));
for k=1:numel(records)
    r=records(k);a=r.analysis;
    if ~any(strcmp(r.condition,groups)) || ~ischar(r.setup_sha256) || ...
            isempty(regexp(r.setup_sha256,'^[0-9a-fA-F]{64}$','once')) || ...
            ~strcmp(r.setup_sha256,records(1).setup_sha256) || ...
            ~iscellstr(r.training_capture_ids) || ...
            ~all(isfield(a,[metrics(1:6) {'capture_id','coverage_pass','seam_observable','evidence_kind', ...
            'target','options','frequency_offset_hz','phase_sign','sample_interval_s','reference_plane'}]))
        error('LFMQuality:Comparison','Changed setup, incomplete analysis or invalid condition.');
    end
    for name={'target','options','frequency_offset_hz','phase_sign','sample_interval_s','reference_plane'}
        if ~isequaln(a.(name{1}),records(1).analysis.(name{1}))
            error('LFMQuality:Comparison','Command, plane, sampling or analysis settings differ across controls.');
        end
    end
    ids{k}=a.capture_id;
    if ~a.coverage_pass || ~a.seam_observable
        error('LFMQuality:Comparison','Missing endpoints/seam/gap cannot pass final-pulse comparison.');
    end
    for name=metrics(1:6)
        v=a.(name{1});
        if ~isnumeric(v) || ~isreal(v) || ~isscalar(v) || ~isfinite(v)
            error('LFMQuality:Comparison','Nonfinite or absent full-pulse metric.');
        end
    end
end
if numel(unique(ids))~=numel(ids)
    error('LFMQuality:Comparison','Repeated capture ID is not an independent repeat.');
end
training=[records.training_capture_ids];
if any(ismember(ids,training)),error('LFMQuality:Comparison','Training and validation captures overlap.');end
comparison.schema='LFM-CONTROL-COMPARISON-1';comparison.hardware_or_rf_acceptance=false;
comparison.capture_ids=ids;comparison.setup_sha256=records(1).setup_sha256;
comparison.resolution=resolution;comparison.groups=struct();comparison.status='NOT_RUN';
comparison.evidence_kinds=unique(arrayfun(@(r) r.analysis.evidence_kind,records,'UniformOutput',false));
for g=1:4
    chosen=records(strcmp({records.condition},groups{g}));
    if numel(chosen)<3
        comparison.reason=['Need >=3 independent captures for ' groups{g}];return
    end
    matrix{g}=zeros(numel(chosen),numel(metrics));
    for k=1:numel(chosen)
        for m=1:6,matrix{g}(k,m)=chosen(k).analysis.(metrics{m});end
        sfdr=chosen(k).sfdr_db;
        if ~isnumeric(sfdr) || ~isreal(sfdr) || ~isscalar(sfdr) || ~isfinite(sfdr)
            comparison.reason='Measured RF SFDR is absent; residual FFT cannot substitute';return
        end
        matrix{g}(k,7)=sfdr;
    end
    matrix{g}(:,[2 5 6])=abs(matrix{g}(:,[2 5 6]));
    comparison.groups.(groups{g})=struct('count',size(matrix{g},1), ...
        'median',median(matrix{g},1),'min',min(matrix{g},[],1), ...
        'max',max(matrix{g},[],1),'sample_std',std(matrix{g},0,1));
end
comparison.metric_order=metrics;comparison.pairs=cell(1,3);
new=median(matrix{4},1);rn=max(matrix{4},[],1)-min(matrix{4},[],1);
limit=cellfun(@(n) resolution.(n),metrics);
failed=false;uncertain=false;
for g=1:3
    old=median(matrix{g},1);ro=max(matrix{g},[],1)-min(matrix{g},[],1);
    bound=max([limit;rn;ro],[],1);delta=old-new;
    pair.baseline=groups{g};pair.repeatability_resolution_bound=bound;
    pair.nonworse=all(new(1:6)<=old(1:6)+bound(1:6));
    pair.legacy_improvement=any(delta(3:4)>=0.1*old(3:4) & delta(3:4)>bound(3:4));
    pair.final_linearity_improvement=any(delta(1:2)>bound(1:2));
    pair.sfdr_nonworse=new(7)>=old(7)-1;
    pair.status='PASS';
    if ~pair.nonworse || new(7)<old(7)-1-bound(7)
        pair.status='FAIL';failed=true;
    elseif ~pair.legacy_improvement || ~pair.final_linearity_improvement || ~pair.sfdr_nonworse
        pair.status='INCONCLUSIVE';uncertain=true;
    end
    comparison.pairs{g}=pair;
end
comparison.status='PASS';
if failed,comparison.status='FAIL';elseif uncertain,comparison.status='INCONCLUSIVE';end
comparison.reason='Compare against off, identity and old; preserve the stronger baseline. Within-resolution improvement is inconclusive.';
end
