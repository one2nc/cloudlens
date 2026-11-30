package render

import (
	"testing"

	"github.com/one2nc/cloudlens/internal/aws"
	"github.com/stretchr/testify/assert"
)

func TestSQSSortByCreated(t *testing.T) {
	rows := RowEvents{
		{Row: Row{ID: "queue-2022", Fields: Fields{"", "", "", "Sat Jan  1 00:00:00 2022"}}},
		{Row: Row{ID: "queue-2023", Fields: Fields{"", "", "", "Sun Dec 31 00:00:00 2023"}}},
		{Row: Row{ID: "queue-2021", Fields: Fields{"", "", "", "Mon Feb  1 00:00:00 2021"}}},
	}

	rows.Sort(3, SQS{}.Header().IsTimeCol(3), false, true)
	assert.Equal(t, []string{"queue-2021", "queue-2022", "queue-2023"}, rowIDs(rows))

	rows.Sort(3, SQS{}.Header().IsTimeCol(3), false, false)
	assert.Equal(t, []string{"queue-2023", "queue-2022", "queue-2021"}, rowIDs(rows))
}

func rowIDs(rows RowEvents) []string {
	ids := make([]string, len(rows))
	for i, row := range rows {
		ids[i] = row.Row.ID
	}
	return ids
}

func TestSQSRender(t *testing.T) {
	resp := aws.SQSResp{Name: "Queue-1", URL: "http://localhost:4566/000000000000", Type: "arn:aws:sqs:us-east-1:000000000000:P", Created: "9:00:00", MessagesAvailable: "10", Encryption: "ASE", MaxMessageSize: "128"}
	var sqs SQS

	r := NewRow(7)
	err := sqs.Render(resp, "sqs", &r)

	assert.Nil(t, err)
	assert.Equal(t, "sqs", r.ID)

	e := Fields{"http://localhost:4566/000000000000", "Queue-1", "arn:aws:sqs:us-east-1:000000000000:P", "9:00:00", "10", "ASE", "128"}
	assert.Equal(t, e, r.Fields[0:])

	headers := sqs.Header()

	assert.Equal(t, 0, headers.IndexOf("URL", false))
	assert.Equal(t, 1, headers.IndexOf("Name", false))
	assert.Equal(t, 2, headers.IndexOf("Type", false))
	assert.Equal(t, 3, headers.IndexOf("Created", false))
	assert.Equal(t, 4, headers.IndexOf("Messages-Available", false))
	assert.Equal(t, 5, headers.IndexOf("Encryption", false))
	assert.Equal(t, 6, headers.IndexOf("Max-Message-Size", true))
}
