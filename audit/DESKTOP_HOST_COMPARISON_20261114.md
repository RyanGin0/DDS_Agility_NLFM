> Historical record: this describes the pre-separation checkout and its original paths; it is not a test of the reorganized tree.

# Desktop release and repository host comparison

The comparison used the clean desktop release at commit
`7a33d72897ca40339ebb9e049dd3447ba531d6d3` and repository main at
`6e48c0393fd363377097b572546efc8f70fad845`. The desktop release was not modified.
Its 916 tracked files were compared with the checkout after normalizing CRLF
and LF. All were present. Five differed: `.gitignore` and the four host files
below. The desktop release's `app/resources` files were also present.

The four host differences were reviewed against the release implementation:

- `app/+radarlab/capabilities.m` describes the historical identity boundary;
  the capability behavior is unchanged.
- `app/config/firmware_capabilities.json` labels the existing PS build identity
  as historical and does not claim this source revision has a matching build.
- `app/source/matlab/cw_hop_control.m` keeps malformed acknowledgements and
  uncertain status inside the unknown-outcome safety boundary.
- `app/source/python/waveform_compiler/protocol.py` validates header identity,
  lengths, and table/LUT CRCs without changing valid serialization.

These differences are retained rather than replaced with the older release
versions. The `.gitignore` adds exclusions for generated audit products.

At this baseline the old `waveform_generator/matlab` tree was isolated from the GUI
path. Thirty files match current host files after newline normalization, but
all have references in the old tree or its tests. Five package-private helpers
are bound to the historical package directory. Deleting those copies in
isolation would break the historical entry points or tests; the old tree also
contains distinct interfaces and analysis code. The pre-existing Python bridge
already routes to the current compiler implementation.

## Local offline verification

Using the clean repository source and without hardware access:

- Host Python discovery: 48 tests passed.
- Historical Python entry tests: 21 tests passed.
- Native C and host vectors: 45 cases passed using the bundled MinGW compiler.
- Vivado 2025.2 RTL behavioral verification: 12 tests passed with the generated
  DDS simulation model; this does not elaborate the full board/RFDC system.
- MATLAB R2026b: 14 host transport/lifecycle tests passed; CW/LFM/NLFM/HOP and
  global RF NLFM selfcheck passed; the current GUI opened and closed offline.

These checks do not establish FPGA timing, physical communication, instrument
behavior, or RF performance. Hardware build evidence is recorded separately.
