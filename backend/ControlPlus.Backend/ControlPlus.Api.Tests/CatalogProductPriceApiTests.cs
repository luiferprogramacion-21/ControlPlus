using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using ControlPlus.Application.Catalog.Contracts;
using ControlPlus.Application.Common;
using ControlPlus.Application.Security.Contracts;
using ControlPlus.Application.Suppliers.Contracts;
using ControlPlus.Infrastructure.Persistence.Official;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.DependencyInjection;
using Xunit;

namespace ControlPlus.Api.Tests;

public sealed partial class CatalogAutomaticInternalCodeApiTests
{
    [Fact, Trait("Category", "Integration")]
    public async Task CatalogPriceMinimum_RejectsCreateAndUpdateWithoutWrites_AndAcceptsOneHundred()
    {
        var scenario = await CreateValidationScenarioAsync();
        using var client = scenario.Client;
        var request = ProductRequest(scenario, null) with { RetailPrice = 100m, WholesalePrice = 100m };
        foreach (var price in new[] { -1m, 0m, 1m, 99m, 100.5m })
        {
            using var retail = await client.PostAsJsonAsync("/api/products", request with { RetailPrice = price });
            Assert.Equal(HttpStatusCode.BadRequest, retail.StatusCode);
            Assert.Contains("$100", await retail.Content.ReadAsStringAsync());
            using var wholesale = await client.PostAsJsonAsync("/api/products", request with { WholesalePrice = price });
            Assert.Equal(HttpStatusCode.BadRequest, wholesale.StatusCode);
        }
        await using var scope = _factory!.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<OfficialControlPlusDbContext>();
        Assert.Equal(0, await db.Producto.CountAsync());
        var product = await ReadProductAsync(await client.PostAsJsonAsync("/api/products", request));
        Assert.Equal(100m, product.RetailPrice);
        Assert.Equal(100m, product.WholesalePrice);
        var audits = await db.EventoAuditoria.CountAsync();
        var update = new UpdateProductRequest(scenario.CategoryId, scenario.UnitId, null, product.InternalCode,
            null, null, false, "Producto editado", null, 100m, null, null, 0, product.Version);
        foreach (var price in new[] { 0m, 1m, 99m, 100.5m })
        {
            Assert.Equal(HttpStatusCode.BadRequest, (await client.PutAsJsonAsync($"/api/products/{product.Id}",
                update with { RetailPrice = price })).StatusCode);
            Assert.Equal(HttpStatusCode.BadRequest, (await client.PutAsJsonAsync($"/api/products/{product.Id}",
                update with { WholesalePrice = price })).StatusCode);
        }
        Assert.Equal(audits, await db.EventoAuditoria.CountAsync());
        var unchanged = await db.Producto.AsNoTracking().SingleAsync();
        Assert.Equal(100m, unchanged.PrecioMinorista);
        Assert.Equal(100m, unchanged.PrecioMayorista);
        Assert.Equal(product.Version, unchanged.Version);
        Assert.Equal(HttpStatusCode.OK, (await client.PutAsJsonAsync($"/api/products/{product.Id}", update)).StatusCode);
    }

    [Fact, Trait("Category", "Integration")]
    public async Task OrderProductWithoutPrice_RequiresSupplierNoInitialStockAndEffectiveOrderPermission()
    {
        var scenario = await CreateValidationScenarioAsync();
        using var client = scenario.Client;
        var supplierResponse = await client.PostAsJsonAsync("/api/suppliers",
            new CreateSupplierRequest(null, null, "Proveedor de pedido", null, null, null, null));
        Assert.Equal(HttpStatusCode.Created, supplierResponse.StatusCode);
        var supplier = (await supplierResponse.Content.ReadFromJsonAsync<SupplierDto>())!;
        var request = ProductRequest(scenario, null) with
        { SupplierId = supplier.Id, RetailPrice = 0m, ForPurchaseOrder = true };
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/api/products",
            request with { ForPurchaseOrder = false })).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/api/products",
            request with { SupplierId = null })).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/api/products",
            request with { InitialQuantity = 1, InitialUnitCost = 0m })).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await client.PostAsJsonAsync("/api/products",
            request with { RetailPrice = 99m })).StatusCode);
        var product = await ReadProductAsync(await client.PostAsJsonAsync("/api/products", request));
        Assert.Equal(0m, product.RetailPrice);
        Assert.Equal(0, product.CurrentStock);
        Assert.Null(product.AverageCost);

        var roles = (await client.GetFromJsonAsync<PagedResult<RoleDto>>("/api/roles?page=1&pageSize=20"))!;
        var supervisor = roles.Items.Single(x => x.Code == RoleCodes.Supervisor);
        const string userName = "catalog.order.permission";
        const string password = "Catalog-Order-2026-Test!";
        var userResponse = await client.PostAsJsonAsync("/api/users",
            new CreateUserRequest(userName, "Supervisor de pedido", password, [supervisor.Id]));
        Assert.Equal(HttpStatusCode.Created, userResponse.StatusCode);
        var user = (await userResponse.Content.ReadFromJsonAsync<UserDto>())!;
        var permissions = (await client.GetFromJsonAsync<PagedResult<PermissionDto>>("/api/permissions?page=1&pageSize=100"))!;
        var orderPermission = permissions.Items.Single(x => x.Code == PermissionCodes.PurchaseOrdersManage);
        Assert.Equal(HttpStatusCode.NoContent, (await client.PutAsJsonAsync(
            $"/api/users/{user.Id}/permissions/{orderPermission.Id}", new SetUserPermissionRequest(false))).StatusCode);
        using var restricted = _factory!.CreateClient();
        await LoginValidationActorAsync(restricted, userName, password);
        Assert.Equal(HttpStatusCode.Forbidden, (await restricted.PostAsJsonAsync("/api/products", request)).StatusCode);
        await using var scope = _factory.Services.CreateAsyncScope();
        var db = scope.ServiceProvider.GetRequiredService<OfficialControlPlusDbContext>();
        Assert.Equal(1, await db.Producto.CountAsync());
    }

}

public sealed class ProductCreateSerializationTests
{
    [Fact]
    public void DefaultOrderIntent_DoesNotChangeExistingCreateIdempotencyPayload()
    {
        var request = new CreateProductRequest(Guid.Empty, Guid.Empty, null, null, null, null, false,
            "Producto", null, 100m, null, null, 0);
        using var normal = JsonDocument.Parse(JsonSerializer.Serialize(request));
        Assert.False(normal.RootElement.TryGetProperty(nameof(CreateProductRequest.ForPurchaseOrder), out _));
        using var order = JsonDocument.Parse(JsonSerializer.Serialize(request with { ForPurchaseOrder = true }));
        Assert.True(order.RootElement.GetProperty(nameof(CreateProductRequest.ForPurchaseOrder)).GetBoolean());
    }
}
