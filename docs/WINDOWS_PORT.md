# Future Windows port

Windows is not an active target. A future TSF host should translate Windows key
events and UTF-16 text at the platform boundary, then call the same C++17 core
used by macOS. No Windows handles, virtual-key constants, or UTF-16 strings may
enter the shared core API.
