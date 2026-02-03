#!/bin/bash

# Usage: ./token_tree.sh "root sentence" depth
# Example: ./token_tree.sh "The quick brown" 3

ROOT_SENTENCE="$1"
MAX_DEPTH="$2"
OUTPUT_FILE="${3:-prediction_tree.json}"
VIZ_FILE="prediction_tree.html"

# Model to use (adjust as needed)
MODEL="llama3.2"

# Initialize output file
echo "[" > "$OUTPUT_FILE"
FIRST_ENTRY=true

# Function to get top 5 token predictions from ollama
# Returns format: token|probability (one per line)
get_predictions() {
    local prompt="$1"
    
    # For demonstration, we'll generate 5 variations by calling multiple times
    # with different temperatures to get diverse predictions
    for i in {1..5}; do
        local temp=$(awk "BEGIN {print 0.6 + $i * 0.15}")
        
        # Generate 3-5 tokens then take the first word
        # This avoids the ellipsis issue with num_predict=1
        local resp=$(curl -s http://localhost:11434/api/generate -d "{
            \"model\": \"$MODEL\",
            \"prompt\": \"Continue this sentence with one word: $prompt\",
            \"stream\": false,
            \"options\": {
                \"num_predict\": 5,
                \"temperature\": $temp,
                \"stop\": [\" \", \"\\n\", \".\", \",\"]
            }
        }")
        
        # Extract response text and get first word
        local tok=$(echo "$resp" | jq -r '.response // empty' | sed 's/^[[:space:]]*//' | sed 's/[[:space:]]*$//' | awk '{print $1}')
        
        # Clean up common artifacts
        tok=$(echo "$tok" | sed 's/[.,;:!?]$//')
        
        # Skip if empty, null, or ellipsis
        if [ -z "$tok" ] || [ "$tok" = "null" ] || [ "$tok" = "..." ]; then
            continue
        fi
        
        # Probability is estimated here - would come from actual logprobs in real implementation
        local prob=$(awk "BEGIN {print 1.0 - ($i - 1) * 0.15}")
        echo "$tok|$prob"
    done | sort -t'|' -k2 -rn | head -5
}

# Recursive function to build prediction tree
predict_recursive() {
    local sentence="$1"
    local depth="$2"
    local path="$3"
    
    # Base case: reached max depth
    if [ "$depth" -ge "$MAX_DEPTH" ]; then
        return
    fi
    
    echo "Processing depth $depth: $sentence" >&2
    
    # Get predictions
    local predictions=$(get_predictions "$sentence")
    
    local idx=0
    while IFS='|' read -r token probability; do
        # Clean token
        token=$(echo "$token" | xargs)
        [ -z "$token" ] && continue
        
        # Build new sentence
        local new_sentence="$sentence $token"
        local new_path="${path}/${idx}"
        
        # Write to output file
        if [ "$FIRST_ENTRY" = true ]; then
            FIRST_ENTRY=false
        else
            echo "," >> "$OUTPUT_FILE"
        fi
        
        cat >> "$OUTPUT_FILE" << EOF
  {
    "depth": $depth,
    "path": "$new_path",
    "sentence": "$new_sentence",
    "token": "$token",
    "probability": $probability,
    "parent_sentence": "$sentence"
  }
EOF
        
        # Recurse
        predict_recursive "$new_sentence" $((depth + 1)) "$new_path"
        
        idx=$((idx + 1))
    done <<< "$predictions"
}

# Function to generate HTML visualization
generate_visualization() {
    cat > "$VIZ_FILE" << 'EOFHTML'
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <title>Token Prediction Tree</title>
    <style>
        body {
            font-family: Arial, sans-serif;
            margin: 0;
            padding: 20px;
            background: #1a1a1a;
            color: #e0e0e0;
        }
        h1 {
            color: #4a9eff;
            margin-bottom: 10px;
        }
        .stats {
            background: #2a2a2a;
            padding: 15px;
            border-radius: 5px;
            margin-bottom: 20px;
        }
        .stats-item {
            margin: 5px 0;
        }
        #graph {
            width: 100%;
            height: 800px;
            border: 1px solid #444;
            border-radius: 5px;
            background: #0a0a0a;
        }
        .controls {
            margin-bottom: 15px;
        }
        .controls button {
            background: #4a9eff;
            color: white;
            border: none;
            padding: 8px 16px;
            margin-right: 10px;
            border-radius: 4px;
            cursor: pointer;
        }
        .controls button:hover {
            background: #357abd;
        }
    </style>
    <script src="https://cdnjs.cloudflare.com/ajax/libs/vis-network/9.1.2/dist/vis-network.min.js"></script>
</head>
<body>
    <h1>Token Prediction Graph</h1>
    <div class="stats" id="stats"></div>
    <div class="controls">
        <button onclick="fitGraph()">Fit to Screen</button>
        <button onclick="togglePhysics()">Toggle Physics</button>
    </div>
    <div id="graph"></div>
    
    <script>
        const data = TREE_DATA_PLACEHOLDER;
        
        // Calculate statistics
        const depths = {};
        const uniqueTokens = new Set();
        data.forEach(item => {
            depths[item.depth] = (depths[item.depth] || 0) + 1;
            uniqueTokens.add(item.token);
        });
        
        // Display statistics
        const statsDiv = document.getElementById('stats');
        statsDiv.innerHTML = `
            <div class="stats-item"><strong>Root Sentence:</strong> ${data[0]?.parent_sentence || 'N/A'}</div>
            <div class="stats-item"><strong>Total Predictions:</strong> ${data.length}</div>
            <div class="stats-item"><strong>Unique Tokens:</strong> ${uniqueTokens.size}</div>
            <div class="stats-item"><strong>Max Depth:</strong> ${Math.max(...data.map(d => d.depth)) + 1}</div>
            <div class="stats-item"><strong>Predictions by Depth:</strong> ${Object.entries(depths).map(([d, c]) => `D${d}:${c}`).join(', ')}</div>
        `;
        
        // Build graph data
        const nodes = [];
        const edges = [];
        const nodeMap = new Map();
        
        // Add root node
        const rootSentence = data[0]?.parent_sentence || 'Root';
        const rootId = 'root';
        nodes.push({
            id: rootId,
            label: rootSentence,
            title: rootSentence,
            color: {
                background: '#4a9eff',
                border: '#357abd'
            },
            font: { color: '#ffffff', size: 16 },
            shape: 'box',
            level: 0
        });
        nodeMap.set(rootSentence, rootId);
        
        // Identify leaf nodes (nodes that have no children)
        const parentSentences = new Set(data.map(item => item.parent_sentence));
        const allSentences = new Set(data.map(item => item.sentence));
        const leafSentences = new Set([...allSentences].filter(s => !parentSentences.has(s)));
        
        // Process each prediction
        data.forEach((item, idx) => {
            const nodeId = `node_${idx}`;
            const sentence = item.sentence;
            
            // Create node if it doesn't exist
            if (!nodeMap.has(sentence)) {
                // Color based on depth
                const hue = (item.depth * 60) % 360;
                const color = `hsl(${hue}, 70%, 50%)`;
                
                // Check if this is a leaf node
                const isLeaf = leafSentences.has(sentence);
                
                nodes.push({
                    id: nodeId,
                    label: item.token,
                    title: `${sentence}\nProb: ${(item.probability * 100).toFixed(1)}%`,
                    color: {
                        background: color,
                        border: `hsl(${hue}, 70%, 40%)`
                    },
                    font: { color: '#ffffff', size: 14 },
                    shape: 'ellipse',
                    level: item.depth + 1,
                    // Store metadata for leaf nodes
                    isLeaf: isLeaf,
                    fullSentence: sentence
                });
                nodeMap.set(sentence, nodeId);
            }
            
            // Find parent node
            const parentId = nodeMap.get(item.parent_sentence);
            const childId = nodeMap.get(sentence);
            
            if (parentId && childId) {
                // Edge width based on probability
                const width = 1 + (item.probability * 4);
                
                // Edge color based on probability
                let edgeColor;
                if (item.probability >= 0.8) edgeColor = '#4CAF50';
                else if (item.probability >= 0.5) edgeColor = '#FFC107';
                else edgeColor = '#FF5722';
                
                edges.push({
                    from: parentId,
                    to: childId,
                    label: `${(item.probability * 100).toFixed(1)}%`,
                    color: {
                        color: edgeColor,
                        highlight: edgeColor,
                        opacity: 0.8
                    },
                    width: width,
                    arrows: {
                        to: {
                            enabled: true,
                            scaleFactor: 0.5
                        }
                    },
                    font: {
                        color: '#ffffff',
                        size: 11,
                        background: '#1a1a1a',
                        strokeWidth: 0
                    },
                    smooth: {
                        type: 'cubicBezier',
                        forceDirection: 'horizontal',
                        roundness: 0.4
                    }
                });
            }
        });
        
        // Create network
        const container = document.getElementById('graph');
        const graphData = {
            nodes: new vis.DataSet(nodes),
            edges: new vis.DataSet(edges)
        };
        
        const options = {
            layout: {
                hierarchical: {
                    direction: 'LR',
                    sortMethod: 'directed',
                    levelSeparation: 200,
                    nodeSpacing: 100,
                    treeSpacing: 150
                }
            },
            physics: {
                enabled: false
            },
            interaction: {
                hover: true,
                navigationButtons: true,
                keyboard: true
            },
            edges: {
                smooth: {
                    type: 'cubicBezier',
                    forceDirection: 'horizontal',
                    roundness: 0.4
                }
            }
        };
        
        const network = new vis.Network(container, graphData, options);
        
        // Add labels for leaf nodes
        network.on('afterDrawing', function(ctx) {
            nodes.forEach(node => {
                if (node.isLeaf) {
                    const position = network.getPositions([node.id])[node.id];
                    if (position) {
                        ctx.font = '12px Arial';
                        ctx.fillStyle = '#aaaaaa';
                        ctx.textAlign = 'left';
                        ctx.textBaseline = 'middle';
                        
                        // Draw the full sentence to the right of the node
                        const x = position.x + 40; // Offset from node
                        const y = position.y;
                        
                        // Draw background box
                        const text = node.fullSentence;
                        const textWidth = ctx.measureText(text).width;
                        ctx.fillStyle = 'rgba(42, 42, 42, 0.9)';
                        ctx.fillRect(x - 5, y - 10, textWidth + 10, 20);
                        
                        // Draw text
                        ctx.fillStyle = '#4a9eff';
                        ctx.fillText(text, x, y);
                    }
                }
            });
        });
        
        // Control functions
        function fitGraph() {
            network.fit();
            network.redraw(); // Redraw to show leaf labels
        }
        
        let physicsEnabled = false;
        function togglePhysics() {
            physicsEnabled = !physicsEnabled;
            network.setOptions({ physics: { enabled: physicsEnabled } });
        }
        
        // Initial fit
        network.once('stabilizationIterationsDone', function() {
            network.fit();
        });
        
        // Redraw on zoom/pan to update leaf labels
        network.on('zoom', function() {
            network.redraw();
        });
        network.on('dragEnd', function() {
            network.redraw();
        });
    </script>
</body>
</html>
EOFHTML

    # Insert JSON data into HTML
    local json_data=$(cat "$OUTPUT_FILE" | sed 's/\\/\\\\/g' | sed 's/"/\\"/g' | tr -d '\n')
    # Use a different approach to avoid sed escaping issues
    local temp_file="${VIZ_FILE}.tmp"
    awk -v data="$json_data" '{gsub(/TREE_DATA_PLACEHOLDER/, data); print}' "$VIZ_FILE" > "$temp_file"
    mv "$temp_file" "$VIZ_FILE"
}

# Validate inputs
if [ -z "$ROOT_SENTENCE" ] || [ -z "$MAX_DEPTH" ]; then
    echo "Usage: $0 \"root sentence\" depth"
    echo "Example: $0 \"The quick brown\" 3"
    echo ""
    echo "Suggested test sentences for variation:"
    echo "  \"In the distant future\"  - sci-fi context"
    echo "  \"The detective found\"    - mystery/crime"
    echo "  \"She decided to\"         - personal narrative"
    echo "  \"Scientists discovered\"  - academic/news"
    exit 1
fi

if ! command -v jq &> /dev/null; then
    echo "Error: jq is required but not installed"
    exit 1
fi

# Check if ollama is running
if ! curl -s http://localhost:11434/api/tags > /dev/null; then
    echo "Error: Ollama not running. Start with 'ollama serve'"
    exit 1
fi

echo "Starting prediction tree generation..."
echo "Root: $ROOT_SENTENCE"
echo "Max depth: $MAX_DEPTH"
echo "Model: $MODEL"
echo ""

# Start recursion
predict_recursive "$ROOT_SENTENCE" 0 "root"

# Close JSON array
echo "" >> "$OUTPUT_FILE"
echo "]" >> "$OUTPUT_FILE"

echo ""
echo "Complete! Results saved to $OUTPUT_FILE"
echo "Total predictions: $(jq length "$OUTPUT_FILE")"

# Generate visualization
echo "Generating visualization..."
generate_visualization
echo "Visualization saved to $VIZ_FILE"
echo "Open $VIZ_FILE in a browser to view the tree"
