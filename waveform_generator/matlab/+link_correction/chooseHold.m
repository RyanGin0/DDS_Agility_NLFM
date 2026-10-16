function [compiled, search] = chooseHold(samples, model, profile, budgetSeconds)
%CHOOSEHOLD Evaluate minimum first, then search larger holds from largest down.
% Optional positive finite budgetSeconds defaults to 60 elapsed seconds.
% The budget is cooperative: preparation / one compileChannel cannot be
% interrupted, but an over-budget result is NEVER returned as an optimum.
% Necessary-condition screens only reject; survivors use compileChannel.
% Invalid input/model errors propagate; only actual quality rejects continue.
started=tic;
if nargin<4, budgetSeconds=60; end
if ~isnumeric(budgetSeconds) || ~isreal(budgetSeconds) || ...
        ~isscalar(budgetSeconds) || ~isfinite(budgetSeconds) || budgetSeconds<=0
    error('WP8B:SearchBudgetOption','Search budget must be positive finite seconds.');
end
if ~isstruct(samples) || ~isfield(samples,'baseline_phase_rad')
    error('WP8B:Samples','Sample trajectory required.');
end
words=numel(samples.baseline_phase_rad)/16;
if words<1 || words>200000 || fix(words)~=words
    error('WP8B:Samples','Invalid number of complete words.');
end
minimum=ceil(words/65536);
search.domain=[minimum words];search.order='minimum-then-descending-larger-integers';
% Allocate once: a rejected candidate must not copy an ever-growing log.
capacity=words-minimum+1;
evaluated=zeros(1,capacity);rejected=zeros(1,capacity);reasons=cell(1,capacity);
compiledHolds=zeros(1,capacity);pruned=zeros(1,capacity);
ne=0;nr=0;nc=0;np=0;
minimumCandidate=evaluate(minimum); % Full validation always precedes screening.
checkBudget();
search.minimum=struct('hold',minimum,'passed',~isempty(minimumCandidate),'metrics',[]);
if ~isempty(minimumCandidate), search.minimum.metrics=minimumCandidate.metrics; end
screen=prepareHoldScreen(samples,model);
checkBudget();
% A failing minimum says nothing about larger holds: center-sampled ZOH quality
% is not monotone. Reuse its result if every larger candidate is rejected.
for hold=words:-1:(minimum+1)
    checkBudget();
    [reject,reason]=rejectHoldScreen(screen,hold,profile);
    if reject
        ne=ne+1;evaluated(ne)=hold;nr=nr+1;rejected(nr)=hold;
        reasons{nr}=reason;np=np+1;pruned(np)=hold;
        continue
    end
    candidate=evaluate(hold);
    checkBudget();
    if ~isempty(candidate)
        compiled=candidate;
        search.selected=hold;
        search.larger_candidates_all_rejected=true;
        finish();
        return
    end
end
if ~isempty(minimumCandidate)
    compiled=minimumCandidate;search.selected=minimum;
    search.larger_candidates_all_rejected=true;
    finish();
    return
end
checkBudget();
error('WP8B:Quality','No hold meets the explicit quality profile in [%u,%u].',minimum,words);

    function candidate=evaluate(hold)
        ne=ne+1;evaluated(ne)=hold;nc=nc+1;compiledHolds(nc)=hold;
        candidate=[];
        try
            candidate=link_correction.compileChannel(samples,model,hold,profile);
        catch failure
            if ~strcmp(failure.identifier,'WP8B:Quality'), rethrow(failure); end
            nr=nr+1;rejected(nr)=hold;reasons{nr}=failure.message;
        end
    end
    function checkBudget()
        if toc(started)>budgetSeconds
            error('WP8B:SearchBudget', ...
                'Hold search exceeded %.6g s after %u candidates; no certified optimum returned.', ...
                budgetSeconds,ne);
        end
    end
    function finish()
        search.evaluated_holds=evaluated(1:ne);
        search.rejected_holds=rejected(1:nr);search.reasons=reasons(1:nr);
        if nr==0, search.rejected_holds=[];search.reasons={}; end
        search.compiled_holds=compiledHolds(1:nc);search.pruned_holds=pruned(1:np);
        search.screening='conservative-necessary-bounds-v1';
        search.phase_screen_enabled=screen.phaseEnabled;
        search.amplitude_screen_enabled=screen.amplitudeEnabled;
        search.budget_seconds=budgetSeconds;
        checkBudget();
        search.elapsed_seconds=toc(started);
    end
end
