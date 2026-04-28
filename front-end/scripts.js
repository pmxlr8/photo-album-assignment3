// Photo Album v1.1 — auto-deployed by CodePipeline at 2026-04-26
// =============================================================
// Configuration — update these after deploying your API Gateway
// =============================================================
const API_BASE_URL = 'https://xvdo2v8616.execute-api.us-east-1.amazonaws.com/v1.2';
const API_KEY = 'jlj0pY6LBY66A8Xgbl61Y4rqSE6DxUOs28SHcNew';

// =============================================================
// Search Photos
// =============================================================
async function searchPhotos() {
    const query = document.getElementById('search-input').value.trim();
    const resultsDiv = document.getElementById('search-results');
    const noResults = document.getElementById('no-results');

    if (!query) {
        alert('Please enter a search term.');
        return;
    }

    // Clear previous results
    resultsDiv.innerHTML = '';
    noResults.classList.add('hidden');

    try {
        // Send GET request to /search?q=<query>
        const response = await fetch(
            `${API_BASE_URL}/search?q=${encodeURIComponent(query)}`,
            {
                method: 'GET',
                headers: {
                    'x-api-key': API_KEY
                }
            }
        );

        if (!response.ok) {
            throw new Error(`HTTP error: ${response.status}`);
        }

        const data = await response.json();
        const photos = data.results || [];

        if (photos.length === 0) {
            noResults.classList.remove('hidden');
            return;
        }

        // Display each photo as a card
        photos.forEach(photo => {
            const card = document.createElement('div');
            card.className = 'photo-card';

            const img = document.createElement('img');
            img.src = photo.url;
            img.alt = (photo.labels || []).join(', ');
            img.onerror = function() {
                this.src = 'data:image/svg+xml,<svg xmlns="http://www.w3.org/2000/svg" width="200" height="180"><rect fill="%23ddd" width="200" height="180"/><text fill="%23999" x="50%" y="50%" text-anchor="middle" dy=".3em" font-size="14">Image not found</text></svg>';
            };

            const labelsDiv = document.createElement('div');
            labelsDiv.className = 'labels';
            (photo.labels || []).forEach(label => {
                const span = document.createElement('span');
                span.textContent = label;
                labelsDiv.appendChild(span);
            });

            card.appendChild(img);
            card.appendChild(labelsDiv);
            resultsDiv.appendChild(card);
        });

    } catch (error) {
        console.error('Search error:', error);
        alert('Search failed. Please try again.');
    }
}

// =============================================================
// Upload Photo
// =============================================================
async function uploadPhoto() {
    const fileInput = document.getElementById('photo-file');
    const customLabels = document.getElementById('custom-labels').value.trim();
    const statusEl = document.getElementById('upload-status');

    if (!fileInput.files || fileInput.files.length === 0) {
        alert('Please select a photo to upload.');
        return;
    }

    const file = fileInput.files[0];
    const fileName = file.name;

    // Determine content type
    let contentType = 'image/jpeg';
    if (fileName.toLowerCase().endsWith('.png')) {
        contentType = 'image/png';
    } else if (fileName.toLowerCase().endsWith('.jpg') || fileName.toLowerCase().endsWith('.jpeg')) {
        contentType = 'image/jpeg';
    }

    // Show uploading status
    statusEl.textContent = 'Uploading...';
    statusEl.className = '';
    statusEl.classList.remove('hidden');

    try {
        // Build headers
        const headers = {
            'Content-Type': contentType,
            'x-api-key': API_KEY
        };

        // Add custom labels header if user provided any
        // This is the key requirement: x-amz-meta-customLabels
        if (customLabels) {
            headers['x-amz-meta-customLabels'] = customLabels;
        }

        // Send PUT request to /photos/{filename}
        // API Gateway is configured as an S3 proxy, so this goes directly to S3
        const response = await fetch(
            `${API_BASE_URL}/photos/${encodeURIComponent(fileName)}`,
            {
                method: 'PUT',
                headers: headers,
                body: file
            }
        );

        if (!response.ok) {
            throw new Error(`Upload failed: ${response.status}`);
        }

        statusEl.textContent = `"${fileName}" uploaded successfully! It will be indexed shortly.`;
        statusEl.className = 'success';

        // Clear the form
        fileInput.value = '';
        document.getElementById('custom-labels').value = '';

    } catch (error) {
        console.error('Upload error:', error);
        statusEl.textContent = `Upload failed: ${error.message}`;
        statusEl.className = 'error';
    }
}

// Allow pressing Enter in the search box to trigger search
document.getElementById('search-input').addEventListener('keypress', function(e) {
    if (e.key === 'Enter') {
        searchPhotos();
    }
});
