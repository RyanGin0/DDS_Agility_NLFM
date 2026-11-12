function c=regenerate(c)
% Deterministic local generation; no global RNG changes or hardware access.
cap=radarlab.capabilities();
validateattributes(c.seed,{'numeric'},{'scalar','integer','>=',1,'<=',cap.max_seed});
c=radarlab.upgradeConfig(c);
if c.hop_custom_table
 c.hop_table_hz=double(c.hop_custom_hz(:)');
 validateattributes(c.hop_table_hz,{'numeric'},{'vector','nonempty','real','finite','>=',cap.rf_band_hz(1),'<=',cap.rf_band_hz(2)});
 assert(numel(c.hop_table_hz)<=cap.hop_max_points,'Radar:Points','频点表最多256项');
else
 validateattributes(c.hop_point_count,{'numeric'},{'scalar','integer','>=',1,'<=',cap.hop_max_points});
 validateattributes([c.hop_min_hz c.hop_max_hz],{'numeric'},{'real','finite','>=',cap.rf_band_hz(1),'<=',cap.rf_band_hz(2)});
 assert(c.hop_max_hz>=c.hop_min_hz,'RadarLab:HopRange','跳频上限不得小于下限');
 c.hop_table_hz=linspace(c.hop_min_hz,c.hop_max_hz,c.hop_point_count);
 stream=RandStream('mt19937ar','Seed',double(c.seed));
 c.codes=randperm(stream,c.hop_point_count);
end
if c.hop_custom_table && strcmp(c.hop_mode,'sequence'),radarlab.validateHopIndices(c.codes,numel(c.hop_table_hz));end
c.hop_preview_codes=radarlab.hopForecast(c.hop_mode,c.seed,c.codes,cap.hop_preview_count,numel(c.hop_table_hz));
c.frequencies_hz=c.hop_table_hz(c.hop_preview_codes);
c.hop_generated_mode=c.hop_mode;c.hop_generated_codes=c.codes;
c.hop_generated_seed=c.seed;c.hop_generated_range_hz=[c.hop_min_hz c.hop_max_hz];
end
