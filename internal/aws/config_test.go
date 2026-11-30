package aws

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	awsV2 "github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/service/s3"

	"github.com/stretchr/testify/assert"
)

func TestGetProfilesCombinesCredentialsAndConfig(t *testing.T) {
	dir := t.TempDir()
	awsDir := filepath.Join(dir, ".aws")
	assert.NoError(t, os.Mkdir(awsDir, 0700))
	credentialsFile := filepath.Join(awsDir, "credentials")
	configFile := filepath.Join(awsDir, "config")

	assert.NoError(t, os.WriteFile(credentialsFile, []byte("[default]\naws_access_key_id=test\n[static]\naws_access_key_id=test\n"), 0600))
	assert.NoError(t, os.WriteFile(configFile, []byte("[default]\nregion=us-east-1\n[profile assumed]\nrole_arn=arn:aws:iam::123456789012:role/test\nsource_profile=static\n[sso-session company]\nsso_region=us-east-1\n"), 0600))
	t.Setenv("HOME", dir)

	profiles, err := GetProfiles()

	assert.NoError(t, err)
	assert.Equal(t, []string{"default", "static", "assumed"}, profiles)
}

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
