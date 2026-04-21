# Smart Photo Album — Cloud Computing Assignment 3

**NYU — Cloud Computing and Big Data Systems — Spring 2026**

An AI-powered photo album web application that allows users to upload photos and search them using natural language. The app uses AWS Rekognition to auto-detect objects in photos, Amazon Lex for natural-language query parsing, and OpenSearch (ElasticSearch) for full-text search over photo labels.

---

## Architecture

```
Frontend S3 Bucket (B1)
        |
        v
   API Gateway  ──PUT /photos──>  S3 Proxy ──> Photos Bucket (B2)
        |                                         |
        |                                   S3 PUT trigger
        |                                         |
        |                                         v
        |                                 LF1 (index-photos)
        |                                   |           |
        |                             Rekognition   headObject
        |                             (detectLabels) (custom labels)
        |                                   |           |
        |                                   v           v
        |                               OpenSearch "photos" index
        |                                         ^
        |                                         |
  GET /search?q=...  ──>  LF2 (search-photos)    |
                              |                   |
                         Amazon Lex          query ES
                       (extract keywords)
```

---

## Repository Structure

```
.
├── front-end/               # Static website (HTML/CSS/JS) hosted on S3
│   ├── index.html
│   ├── scripts.js
│   └── styles.css
│
├── lambda-functions/        # AWS Lambda functions (Python 3.12)
│   ├── index-photos/        # LF1 — triggered by S3 PUT, indexes photos
│   │   ├── lambda_function.py
│   │   └── requirements.txt
│   └── search-photos/       # LF2 — handles search queries via API Gateway
│       ├── lambda_function.py
│       └── requirements.txt
│
└── other-scripts/
    ├── cloudformation-template.yaml  # T1 — IaC template
    └── buildspec.yml                 # CodeBuild spec for CI/CD pipeline
```

---

## AWS Services Used

| Service | Purpose |
|---------|---------|
| **S3** | Static hosting (frontend) + photo storage |
| **Lambda** | Indexing function (LF1) + Search function (LF2) |
| **API Gateway** | REST API with S3-proxy upload + Lambda search endpoint |
| **Rekognition** | Auto-detect objects/scenes in photos |
| **Lex V2** | Natural language understanding for search queries |
| **OpenSearch** | Full-text search index for photo labels |
| **CodePipeline** | CI/CD — auto-deploy Lambdas and frontend on Git push |
| **CodeBuild** | Package Lambda zip artifacts |
| **CloudFormation** | Infrastructure-as-Code |
| **IAM** | Service roles and permissions |

---

## Features

- **Upload photos via web UI** with optional custom labels
- **Auto-labeling** via AWS Rekognition (detects objects, scenes, animals, etc.)
- **Custom labels** appended via `x-amz-meta-customLabels` HTTP header
- **Natural-language search** via Amazon Lex (handles keyword, single-sentence, multi-term queries)
- **CI/CD pipelines** trigger on GitHub commits to auto-deploy Lambdas and frontend
- **CloudFormation template** spins up the core infrastructure

---

## API Endpoints

### `PUT /photos/{filename}`
Upload a photo. Supports custom labels via `x-amz-meta-customLabels` header (comma-separated).

**Request headers:**
- `Content-Type`: `image/jpeg` / `image/png`
- `x-api-key`: API key
- `x-amz-meta-customLabels`: `Sam, Birthday` (optional)

**Body:** binary photo data

### `GET /search?q={query}`
Search photos by natural language query.

**Example:** `GET /search?q=show+me+dogs+and+cats`

**Response:**
```json
{
  "results": [
    {
      "url": "https://bucket.s3.amazonaws.com/dog.jpg",
      "labels": ["dog", "animal", "outdoor", "buddy"]
    }
  ]
}
```

---

## OpenSearch Document Schema

```json
{
  "objectKey": "my-photo.jpg",
  "bucket": "my-photo-bucket",
  "createdTimestamp": "2026-04-12T18:08:59",
  "labels": ["person", "dog", "ball", "park", "buddy"]
}
```

---

## Deployment

### Prerequisites
- AWS CLI configured (`aws configure`)
- An S3 bucket for CloudFormation artifacts
- GitHub account (for CodePipeline)

### Lambda Deployment
```bash
cd lambda-functions/index-photos
pip install -r requirements.txt -t .
zip -r index-photos.zip .
aws lambda update-function-code --function-name index-photos --zip-file fileb://index-photos.zip
```

Same process for `search-photos`.

### CloudFormation
```bash
aws cloudformation create-stack \
  --stack-name photo-album-stack \
  --template-body file://other-scripts/cloudformation-template.yaml \
  --capabilities CAPABILITY_NAMED_IAM
```

### Frontend
```bash
aws s3 sync front-end/ s3://your-frontend-bucket/
```

---

## CI/CD

- **Backend pipeline (P1):** Watches backend repo -> CodeBuild packages Lambdas -> Deploys to AWS Lambda.
- **Frontend pipeline (P2):** Watches frontend repo -> Deploys static files to S3 frontend bucket.

---

## Acceptance Criteria (from assignment spec)

- [x] CloudFormation template provisions core resources (Lambdas, API Gateway, both S3 buckets)
- [x] CodePipeline auto-deploys on GitHub commits
- [x] `x-amz-meta-customLabels` fully supported end-to-end
- [x] Search by any Rekognition label returns matching photos
- [x] Search by any custom label returns matching photos
- [x] Multi-keyword queries work (`"show me cats and dogs"`)
