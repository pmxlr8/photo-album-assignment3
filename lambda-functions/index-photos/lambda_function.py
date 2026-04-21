import json
import boto3
import datetime
import urllib.parse
from opensearchpy import OpenSearch, RequestsHttpConnection
from requests_aws4auth import AWS4Auth

# AWS region
REGION = 'us-east-1'

# OpenSearch configuration
# Replace with your OpenSearch domain endpoint (without https://)
OPENSEARCH_HOST = 'search-photos-4xw26uzr4smujn63frnxla3rgi.us-east-1.es.amazonaws.com'

def get_opensearch_client():
    """
    Create an OpenSearch client authenticated via IAM (SigV4).
    This way the Lambda's IAM role is used for authentication —
    no hardcoded passwords needed.
    """
    credentials = boto3.Session().get_credentials()
    awsauth = AWS4Auth(
        credentials.access_key,
        credentials.secret_key,
        REGION,
        'es',
        session_token=credentials.token
    )

    client = OpenSearch(
        hosts=[{'host': OPENSEARCH_HOST, 'port': 443}],
        http_auth=awsauth,
        use_ssl=True,
        verify_certs=True,
        connection_class=RequestsHttpConnection
    )
    return client


def lambda_handler(event, context):
    """
    Triggered by S3 PUT event when a photo is uploaded to bucket B2.

    Flow:
    1. Extract bucket name and object key from the S3 event
    2. Call Rekognition detectLabels to identify objects in the photo
    3. Call S3 headObject to retrieve custom labels from metadata
    4. Combine all labels and index into OpenSearch
    """
    print(f"Event received: {json.dumps(event)}")

    s3_client = boto3.client('s3')
    rekognition_client = boto3.client('rekognition')

    # --- Step 1: Extract S3 object info from the PUT event ---
    record = event['Records'][0]
    bucket = record['s3']['bucket']['name']
    key = urllib.parse.unquote_plus(record['s3']['object']['key'])

    print(f"Processing photo: s3://{bucket}/{key}")

    # --- Step 2: Detect labels using Rekognition ---
    rekognition_response = rekognition_client.detect_labels(
        Image={
            'S3Object': {
                'Bucket': bucket,
                'Name': key
            }
        },
        MaxLabels=10,
        MinConfidence=70  # Only include labels with >= 70% confidence
    )

    # Extract label names and convert to lowercase
    labels = [label['Name'].lower() for label in rekognition_response['Labels']]
    print(f"Rekognition labels: {labels}")

    # --- Step 3: Get custom labels from S3 object metadata ---
    # When you upload with header 'x-amz-meta-customLabels': 'Sam, Sally'
    # S3 stores it and headObject returns it in Metadata as 'customlabels' (lowercase)
    head_response = s3_client.head_object(Bucket=bucket, Key=key)
    metadata = head_response.get('Metadata', {})

    custom_labels_str = metadata.get('customlabels', '')
    if custom_labels_str:
        custom_labels = [label.strip().lower() for label in custom_labels_str.split(',') if label.strip()]
        labels.extend(custom_labels)
        print(f"Custom labels added: {custom_labels}")

    # --- Step 4: Build the JSON document for OpenSearch ---
    document = {
        'objectKey': key,
        'bucket': bucket,
        'createdTimestamp': datetime.datetime.now().isoformat(),
        'labels': labels
    }

    print(f"Indexing document: {json.dumps(document)}")

    # --- Step 5: Index into OpenSearch ---
    os_client = get_opensearch_client()

    response = os_client.index(
        index='photos',
        body=document,
        refresh='true'  # Make the document immediately searchable
    )

    print(f"OpenSearch response: {json.dumps(response)}")

    return {
        'statusCode': 200,
        'body': json.dumps('Photo indexed successfully')
    }
