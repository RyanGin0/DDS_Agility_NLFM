function words = duration_to_channel_words(durationSeconds)
%DURATION_TO_CHANNEL_WORDS Accept only exact integral 400 MHz word counts.
if ischar(durationSeconds) || isstring(durationSeconds)
    durationSeconds = str2double(durationSeconds);
end
if ~(isnumeric(durationSeconds) && isreal(durationSeconds) && isscalar(durationSeconds))
    error('WP8A:Validation', 'duration must be a scalar');
end
durationSeconds = double(durationSeconds);
rawWords = durationSeconds * 400000000;
if ~(isfinite(rawWords) && durationSeconds > 0 && fix(rawWords) == rawWords)
    error('WP8A:Validation', 'duration is not an integer 400 MHz word');
end
if rawWords < 1 || rawWords > 200000
    error('WP8A:Validation', 'duration outside 1..200000 channel words');
end
words = rawWords;
end
