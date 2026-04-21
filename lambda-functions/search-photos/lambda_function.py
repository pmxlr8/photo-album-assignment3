import json
import boto3
from opensearchpy import OpenSearch, RequestsHttpConnection
from requests_aws4auth import AWS4Auth

# AWS region
REGION = 'us-east-1'

# OpenSearch configuration
# Replace with your OpenSearch domain endpoint (without https://)
OPENSEARCH_HOST = 'search-photos-4xw26uzr4smujn63frnxla3rgi.us-east-1.es.amazonaws.com'

# Lex V2 configuration
# Replace these after creating your Lex bot
LEX_BOT_ID = 'VDTODXMGFS'
LEX_BOT_ALIAS_ID = 'BKRD8DMWWM'
LEX_LOCALE_ID = 'en_US'


def get_opensearch_client():
    """
    Create an OpenSearch client authenticated via IAM (SigV4).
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


def extract_keywords_from_lex(query):
    """
    Send the user's natural language query to Lex V2.
    Lex parses the query using the SearchIntent and extracts
    keyword slot values.

    Example:
        Input:  "show me photos with dogs and cats"
        Output: ["dogs", "cats"]
    """
    lex_client = boto3.client('lexv2-runtime')

    response = lex_client.recognize_text(
        botId=LEX_BOT_ID,
        botAliasId=LEX_BOT_ALIAS_ID,
        localeId=LEX_LOCALE_ID,
        sessionId='photo-search-session',
        text=query
    )

    print(f"Lex response: {json.dumps(response, default=str)}")

    keywords = []

    # Extract slot values from the Lex response
    session_state = response.get('sessionState', {})
    intent = session_state.get('intent', {})
    slots = intent.get('slots', {})

    for slot_name, slot_data in slots.items():
        if slot_data and slot_data.get('value', {}).get('interpretedValue'):
            keyword = slot_data['value']['interpretedValue'].strip().lower()
            if keyword:
                keywords.append(keyword)

    print(f"Extracted keywords: {keywords}")
    return keywords


def search_opensearch(keywords):
    """
    Query OpenSearch for photos whose labels match any of the keywords.

    Uses a bool query with 'should' clauses (logical OR).
    minimum_should_match=1 means at least one keyword must be in the labels.
    """
    os_client = get_opensearch_client()

    # Build query: match photos that have ANY of the keywords in their labels
    should_clauses = [{'match': {'labels': keyword}} for keyword in keywords]

    query = {
        'size': 50,  # Return up to 50 results
        'query': {
            'bool': {
                'should': should_clauses,
                'minimum_should_match': 1
            }
        }
    }

    print(f"OpenSearch query: {json.dumps(query)}")

    response = os_client.search(
        index='photos',
        body=query
    )

    print(f"OpenSearch returned {response['hits']['total']['value']} results")

    # Format results as per API spec
    results = []
    for hit in response['hits']['hits']:
        source = hit['_source']
        photo_url = f"https://{source['bucket']}.s3.amazonaws.com/{source['objectKey']}"
        results.append({
            'url': photo_url,
            'labels': source['labels']
        })

    return results


def lambda_handler(event, context):
    """
    Invoked by API Gateway GET /search?q={query text}

    Flow:
    1. Extract the search query 'q' from the request
    2. Send query to Lex to disambiguate and extract keywords
    3. If keywords found, search OpenSearch and return results
    4. If no keywords, return empty results
    """
    print(f"Event received: {json.dumps(event)}")

    # Extract query parameter 'q'
    query = event.get('queryStringParameters', {})
    if query:
        query = query.get('q', '')
    else:
        query = ''

    print(f"Search query: {query}")

    # Build standard CORS headers for every response
    headers = {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Headers': 'Content-Type,X-Amz-Date,Authorization,X-Api-Key,X-Amz-Security-Token',
        'Access-Control-Allow-Methods': 'GET,OPTIONS'
    }

    if not query:
        return {
            'statusCode': 200,
            'headers': headers,
            'body': json.dumps({'results': []})
        }

    # Step 1: Use Lex to extract keywords from the natural language query
    keywords = extract_keywords_from_lex(query)

    if not keywords:
        return {
            'statusCode': 200,
            'headers': headers,
            'body': json.dumps({'results': []})
        }

    # Step 2: Search OpenSearch with the extracted keywords
    results = search_opensearch(keywords)

    return {
        'statusCode': 200,
        'headers': headers,
        'body': json.dumps({'results': results})
    }
