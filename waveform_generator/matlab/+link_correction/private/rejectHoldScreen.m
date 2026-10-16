function [reject,reason] = rejectHoldScreen(screen,hold,quality)
%REJECTHOLDSCREEN Conservative necessary bounds; never accepts a candidate.
% For a constant phase q in a block, sum |exp(i*r)-exp(i*q)|^2 has
% minimum 2*(blockLength-abs(sum(exp(i*r)))). Chord <= wrapped distance.
% Prefix summation error per component <= gamma_j*j, gamma_j=j*u/(1-j*u).
% Here N<=3.2e6. 8*eps*j^2 exceeds the complex prefix/subtraction error;
% a separate RMS allowance covers residual / phaseError / mod rounding.
% Borderline candidates always go through the unchanged full compiler.
reject=false;reason='';
n=screen.count;
first=(0:ceil(n/(16*hold))-1)'*(16*hold)+1;
last=min(first+16*hold-1,n);
k=numel(first);
if screen.phaseEnabled
    sums=screen.prefix(last+1)-screen.prefix(first);
    prefixError=8*eps*(last.^2+(first-1).^2)+128*eps*(last-first+1);
    upper=sum(abs(sums)+prefixError);
    % Also cover abs, summation of block norms, N subtraction and division.
    chordSquared=max(0,2*(n-upper)/n-64*eps*(n+k+1));
    lower=max(0,sqrt(chordSquared)-screen.phaseAllowance);
    % The full mean/square/sqrt may round downward: inflate its threshold.
    threshold=double(quality.max_phase_rms_rad)*(1+16*n*eps)+64*eps;
    if lower>threshold
        reject=true;reason='necessary phase chord RMS lower bound exceeds profile';
        return
    end
end
if screen.amplitudeEnabled
    % Any sampled pair in the SAME block shares its quantized gain. Its
    % |H| ratio lower-bounds the global ripple, regardless of monotonicity.
    % A zero gain makes the full ripple Inf/NaN and cannot pass a finite limit.
    middle=floor((first+last)/2);
    a=screen.magnitude(first);b=screen.magnitude(middle);c=screen.magnitude(last);
    ratio=max(max(a,b),c)./min(min(a,b),c);
    lower=20*log10(max(ratio))-1e-9;
    if lower>double(quality.max_amplitude_ripple_db)
        reject=true;reason='necessary within-block amplitude ripple lower bound exceeds profile';
    end
end
end
