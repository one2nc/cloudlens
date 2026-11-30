package aws

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	awsV2 "github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/s3"

	"github.com/stretchr/testify/assert"
)

func TestGetLocalstackCfgFallsBackToStaticCredsWithNoRealCredsConfigured(t *testing.T) {
	os.Unsetenv("AWS_ACCESS_KEY_ID")
	os.Unsetenv("AWS_SECRET_ACCESS_KEY")
	os.Unsetenv("AWS_PROFILE")

	cfg, err := GetLocalstackCfg("us-east-1")
	assert.Nil(t, err)

	got, err := cfg.Credentials.Retrieve(context.TODO())
	assert.Nil(t, err)

	assert.Equal(t, "test", got.AccessKeyID)
	assert.Equal(t, "test", got.SecretAccessKey)
}

func TestGetLocalstackCfgSendsS3RequestsPathStyle(t *testing.T) {
	var gotPath string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		w.Header().Set("Content-Type", "application/xml")
		_, _ = w.Write([]byte(`<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/"></ListBucketResult>`))
	}))
	defer server.Close()
	t.Setenv("LOCALSTACK_PORT", server.URL[strings.LastIndex(server.URL, ":")+1:])

	cfg, err := GetLocalstackCfg("us-east-1")
	assert.Nil(t, err)

	_, err = s3.NewFromConfig(cfg).ListObjectsV2(context.TODO(), &s3.ListObjectsV2Input{Bucket: awsV2.String("cl-bucket")})
	assert.Nil(t, err)

	assert.Equal(t, "/cl-bucket", gotPath)
}
