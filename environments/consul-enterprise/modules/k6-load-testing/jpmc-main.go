package main

import (
	"context"
	"fmt"
	"log"
	"strings"
	"sync"

	api "github.com/hashicorp/consul/api"
)

func NewConsulClient(address, token string) (*api.Client, error) {
	config := api.DefaultConfig()
	config.Address = address
	config.Token = token
	return api.NewClient(config)
}

func createPartition(client *api.Client, partitionName string) {
	partition := &api.Partition{
		Name:           partitionName,
		DisableGossip:  true,
	}
	_, _, err := client.Partitions().Create(context.Background(), partition, &api.WriteOptions{})
	if err != nil {
		log.Printf("Error creating partition %s: %v", partitionName, err)
		return
	}
	log.Printf("Successfully created partition: %s", partitionName)
}

func createPartitions(client *api.Client, partitionCount, goroutineCount int) {
	var wg sync.WaitGroup
	partitionChan := make(chan string, partitionCount)

	go func() {
		for i := 1; i <= partitionCount; i++ {
			partitionChan <- fmt.Sprintf("partition-%d", i)
		}
		close(partitionChan)
	}()

	for i := 0; i < goroutineCount; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for partitionName := range partitionChan {
				createPartition(client, partitionName)
			}
		}()
	}

	wg.Wait()
}

func createNamespace(client *api.Client, partitionName, namespaceName string) error {
	namespace := &api.Namespace{Name: namespaceName}
	_, _, err := client.Namespaces().Create(namespace, &api.WriteOptions{
		Partition: partitionName,
	})
	if err != nil {
		log.Printf("Error creating namespace %s in partition %s: %v", namespaceName, partitionName, err)
		return err
	}
	log.Printf("Successfully created namespace: %s in partition: %s", namespaceName, partitionName)
	return nil
}

func createNamespaces(client *api.Client, partitionName string, namespaceCount, goroutineCount int) {
	var wg sync.WaitGroup
	namespaceChan := make(chan string, namespaceCount)

	go func() {
		for i := 1; i <= namespaceCount; i++ {
			namespaceChan <- fmt.Sprintf("%s-namespace-%d", partitionName, i)
		}
		close(namespaceChan)
	}()

	for i := 0; i < goroutineCount; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for namespaceName := range namespaceChan {
				err := createNamespace(client, partitionName, namespaceName)
				if err != nil {
					log.Printf("Error creating namespace %s: %v", namespaceName, err)
				}
			}
		}()
	}

	wg.Wait()
}

func registerService(client *api.Client, partitionName, namespaceName, serviceName string, serviceID int) error {
	service := &api.CatalogRegistration{
		Node:    "external-node",
		Address: "127.0.0.1",
		Service: &api.AgentService{
			ID:      fmt.Sprintf("%s-%s-service-%d", partitionName, namespaceName, serviceID),
			Service: serviceName,
			Address: "127.0.0.1",
			Port:    443,
			Tags:    []string{"tag1", "tag2"},
		},
		Check: &api.AgentCheck{
			Node:      "external-node",
			CheckID:   fmt.Sprintf("service:%s-%s-service-%d", partitionName, namespaceName, serviceID),
			Name:      fmt.Sprintf("%s health check", serviceName),
			Status:    "passing",
			ServiceID: fmt.Sprintf("%s-%s-service-%d", partitionName, namespaceName, serviceID),
			Definition: api.HealthCheckDefinition{
				HTTP: fmt.Sprintf("https://127.0.0.1:443/status/leader"),
			},
		},
	}

	_, err := client.Catalog().Register(service, &api.WriteOptions{
		Partition: partitionName,
		Namespace: namespaceName,
	})
	if err != nil {
		log.Printf("Error registering service %s in namespace %s of partition %s: %v", serviceName, namespaceName, partitionName, err)
		return err
	}

	log.Printf("Successfully registered service: %s in namespace %s of partition %s", serviceName, namespaceName, partitionName)
	return nil
}

func registerServices(client *api.Client, partitionName, namespaceName string, serviceCount int) {
	for serviceID := 1; serviceID <= serviceCount; serviceID++ {
		serviceName := fmt.Sprintf("%s-%s-service-%d", partitionName, namespaceName, serviceID)
		retries := 3
		for attempt := 1; attempt <= retries; attempt++ {
			err := registerService(client, partitionName, namespaceName, serviceName, serviceID)
			if err != nil {
				if strings.Contains(err.Error(), "500") {
					log.Printf("Retrying service registration for %s (attempt %d/%d) due to error: %v", serviceName, attempt, retries, err)
					continue
				}
				log.Printf("Error registering service %s: %v", serviceName, err)
			} else {
				log.Printf("Successfully registered service: %s", serviceName)
				break
			}
		}
	}
}

func main() {
	address := "https://e919857-server-1.dev.awsbeta.jpmchase.net"
	token := "7c032c27-71d4-21f6-888e-fb650bb4cfbe"

	client, err := NewConsulClient(address, token)
	if err != nil {
		log.Fatalf("Error creating Consul client: %v", err)
	}

	partitionCount := 1
	namespaceCount := 100000
	serviceCount := 10
	goroutineCount := 1000

	createPartitions(client, partitionCount, 1)

	var wg sync.WaitGroup
	for i := 1; i <= partitionCount; i++ {
		partitionName := fmt.Sprintf("partition-%d", i)
		namespaceChan := make(chan int, namespaceCount)

		go func() {
			for j := 25998; j <= namespaceCount; j++ {
				namespaceChan <- j
			}
			close(namespaceChan)
		}()

		for g := 0; g < goroutineCount; g++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				for namespaceIndex := range namespaceChan {
					namespaceName := fmt.Sprintf("%s-namespace-%d", partitionName, namespaceIndex)
					registerServices(client, partitionName, namespaceName, serviceCount)
				}
			}()
		}
	}
	wg.Wait()
}
