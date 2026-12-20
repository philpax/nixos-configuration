function polytoken-local --description 'Switch polytoken config to local models and reload all daemons'
    polytoken-set-models \
        ananke-mindgame/qwen4-35b-a3b-nvfp4-c1-1m \
        ananke-mindgame/inkling-2-mini-q8-basalt-fp8-vision-c1-262k \
        ananke-mindgame/gemma-4-31b-it-qat-q4kxl-mtp2-q8kv-c1-120k
end