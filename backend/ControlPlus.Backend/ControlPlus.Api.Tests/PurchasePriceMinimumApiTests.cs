using System.Net;
using System.Net.Http.Json;
using ControlPlus.Application.Catalog.Contracts;
using Xunit;

namespace ControlPlus.Api.Tests;

public sealed partial class PurchasesApiFlowTests
{
    [Fact, Trait("Category", "Integration")]
    public async Task NewRetailPrice_RequiresOneHundred_InDirectPurchaseAndOrderReceipt()
    {
        using var client = Client();
        var users = await BootstrapAsync(client);
        Bearer(client, users.Admin.Token.AccessToken);
        var supplier = await SupplierAsync(client, "Proveedor precio mínimo");
        var direct = await ProductAsync(client, supplier.Id, "MIN-PRICE-DIRECT", null);
        var ordered = await ProductAsync(client, supplier.Id, "MIN-PRICE-ORDER", null);
        foreach (var invalid in new[] { 0m, 1m, 99m, 100.5m })
        {
            using var rejected = await client.PostAsJsonAsync("/api/purchases", Body(supplier.Id, null,
                "NO_DISCRIMINADO", new Line(direct.Id, 1, 10m, null, invalid)));
            Assert.Equal(HttpStatusCode.BadRequest, rejected.StatusCode);
            Assert.Contains("$100", await rejected.Content.ReadAsStringAsync());
        }
        var unchanged = await ReadAsync<ProductDto>(await client.GetAsync($"/api/products/{direct.Id}"), HttpStatusCode.OK);
        Assert.Equal(1000m, unchanged.RetailPrice);
        Assert.Equal(0, unchanged.CurrentStock);
        var draft = await CreateDraftAsync(client, Body(supplier.Id, null,
            "NO_DISCRIMINADO", new Line(direct.Id, 1, 10m, null, 100m)));
        await ReadJsonAsync(await ConfirmAsync(client, draft.GetProperty("id").GetGuid(),
            "minimum-direct", draft.GetProperty("version").GetInt64()), HttpStatusCode.OK);
        Assert.Equal(100m, (await ReadAsync<ProductDto>(await client.GetAsync($"/api/products/{direct.Id}"), HttpStatusCode.OK)).RetailPrice);

        var order = await ReadJsonAsync(await client.PostAsJsonAsync("/api/purchase-orders", new
        {
            supplierId = supplier.Id,
            lines = new[] { new { productId = ordered.Id, requestedQuantity = 1, estimatedUnitCost = 10m } }
        }), HttpStatusCode.Created);
        var orderId = order.GetProperty("id").GetGuid();
        var sent = await ReadJsonAsync(await client.PostAsJsonAsync($"/api/purchase-orders/{orderId}/send",
            new { expectedVersion = order.GetProperty("version").GetInt64() }), HttpStatusCode.OK);
        var orderLineId = Assert.Single(sent.GetProperty("lines").EnumerateArray()).GetProperty("id").GetGuid();
        foreach (var invalid in new[] { 0m, 1m, 99m, 100.5m })
        {
            using var rejected = await ReceiveOrderAsync(client, orderId, $"minimum-rejected-{invalid}", Receipt(invalid));
            Assert.Equal(HttpStatusCode.BadRequest, rejected.StatusCode);
            Assert.Contains("$100", await rejected.Content.ReadAsStringAsync());
        }
        var stillPending = await ReadAsync<ProductDto>(await client.GetAsync($"/api/products/{ordered.Id}"), HttpStatusCode.OK);
        Assert.Equal(1000m, stillPending.RetailPrice);
        Assert.Equal(0, stillPending.CurrentStock);
        await ReadJsonAsync(await ReceiveOrderAsync(client, orderId, "minimum-receipt", Receipt(100m)), HttpStatusCode.Created);
        var received = await ReadAsync<ProductDto>(await client.GetAsync($"/api/products/{ordered.Id}"), HttpStatusCode.OK);
        Assert.Equal(100m, received.RetailPrice);
        Assert.Equal(1, received.CurrentStock);

        object Receipt(decimal price) => new
        {
            expectedOrderVersion = sent.GetProperty("version").GetInt64(),
            invoiceDate = "2026-12-02", vatMode = "NO_DISCRIMINADO",
            lines = new[] { new { orderLineId, productId = ordered.Id, quantity = 1, unitCost = 10m, newRetailPrice = price } }
        };
    }
}
