function screen = prepareHoldScreen(samples,model)
%PREPAREHOLDSCREEN Per-call immutable cache; called AFTER minimum validation.
base=double(samples.baseline_phase_rad(:));
target=double(samples.target_phase_rad(:));
response=link_correction.evaluateLink(model,double(samples.frequency_hz(:)));
linkPhase=unwrap(angle(response));
screen.count=numel(base);
screen.magnitude=abs(response);
screen.amplitudeEnabled=all(isfinite(screen.magnitude)) && ...
    min(screen.magnitude)>=1e-100 && max(screen.magnitude)<=1e100;
% Large common-mode phases can destroy base+code+linkPhase-target accuracy.
% Do not apply algebraic equivalence there. The original compiler is retained.
scale=max(abs(base))+max(abs(target))+max(abs(linkPhase))+8*pi;
screen.phaseEnabled=isfinite(scale) && scale<=1e6;
% A later center may overflow interpolation of huge residuals even when the
% minimum center did not. Preserve that compiler error, not an amplitude skip.
screen.amplitudeEnabled=screen.amplitudeEnabled && screen.phaseEnabled;
screen.prefix=[];
screen.phaseAllowance=0;
if screen.phaseEnabled
    residual=target-base-linkPhase; % Same operation order as compileChannel.
    screen.prefix=[complex(0);cumsum(exp(1i*residual))];
    % Covers residual subtraction, compiler's three additions/subtractions,
    % phase-code multiplication, mod reduction and elementary function error.
    % Chord distance and circular geodesic distance are 1-Lipschitz in angle.
    screen.phaseAllowance=256*eps*scale;
end
end
